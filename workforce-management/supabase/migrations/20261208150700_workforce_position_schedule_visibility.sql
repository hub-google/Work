
-- Role / organization schedule visibility. No permissions to edit shifts or approve requests are granted here.
create table if not exists wm_private.schedule_visibility_config (
 tenant_id uuid primary key references public.wm_tenants(id) on delete cascade,
 rules jsonb not null check(jsonb_typeof(rules)='array'),
 revision bigint not null default 1,
 updated_by uuid not null,
 updated_at timestamptz not null default now()
);
alter table wm_private.schedule_visibility_config enable row level security;
revoke all on wm_private.schedule_visibility_config from public,anon,authenticated;
create table if not exists wm_private.schedule_visibility_history (
 tenant_id uuid not null references public.wm_tenants(id) on delete cascade,
 revision bigint not null, rules jsonb not null, updated_by uuid not null, updated_at timestamptz not null default now(),
 primary key(tenant_id,revision)
);
alter table wm_private.schedule_visibility_history enable row level security;
revoke all on wm_private.schedule_visibility_history from public,anon,authenticated;

create or replace function wm_private.schedule_visibility_members(p_tenant uuid,p_actor uuid,p_rules jsonb)
returns table(member_id uuid) language sql stable security definer set search_path='' as $$
 with recursive
 members as (select * from public.wm_members where tenant_id=p_tenant and status='active'),
 actor as (select * from members where id=p_actor),
 tree(ancestor,descendant) as (
   select id,id from public.wm_departments where tenant_id=p_tenant
   union select t.ancestor,d.id from tree t join public.wm_departments d on d.parent_department_id=t.descendant and d.tenant_id=p_tenant
 ),
 membership as (select m.id,x.unit from members m cross join lateral unnest(array_prepend(m.department_id,coalesce(m.org_secondary_unit_ids,'{}'::uuid[]))) x(unit) where x.unit is not null),
 reports(id) as (select m.id from members m where m.reports_to=p_actor and m.id<>p_actor union select m.id from members m join reports r on m.reports_to=r.id where m.id<>p_actor),
 applicable as (
 select r.rule from actor a cross join lateral jsonb_array_elements(p_rules) r(rule)
 where (coalesce(r.rule->>'actor_title','')='' or a.job_title=r.rule->>'actor_title')
 and (coalesce(r.rule->>'actor_member','')='' or a.id::text=r.rule->>'actor_member')
 and (coalesce(r.rule->>'actor_unit','')='' or exists(select 1 from membership m join tree t on t.descendant=m.unit where m.id=a.id and t.ancestor::text=r.rule->>'actor_unit'))
 ),
 matched as (
 select m.id, r.rule->>'effect' as effect
 from members m cross join actor a cross join applicable r
 where (coalesce(r.rule->>'target_title','')='' or m.job_title=r.rule->>'target_title')
 and (coalesce(r.rule->>'target_member','')='' or m.id::text=r.rule->>'target_member')
 and (
   (r.rule->'scopes') ? 'company'
   or ((r.rule->'scopes') ? 'self' and m.id=a.id)
   or ((r.rule->'scopes') ? 'direct' and m.reports_to=a.id)
   or ((r.rule->'scopes') ? 'reports' and m.id in (select id from reports))
   or ((r.rule->'scopes') ? 'managed' and wm_private.manager_covers(p_tenant,a.id,m.id))
   or ((r.rule->'scopes') ? 'superior' and m.id=a.reports_to)
   or exists(select 1 from membership mu where mu.id=m.id and (
     exists(select 1 from membership au where au.id=a.id and (
       ((r.rule->'scopes') ? 'unit' and mu.unit=au.unit)
       or ((r.rule->'scopes') ? 'children' and exists(select 1 from tree t where t.ancestor=au.unit and t.descendant=mu.unit))
       or ((r.rule->'scopes') ? 'parent' and exists(select 1 from public.wm_departments d join tree t on t.ancestor=d.parent_department_id where d.id=au.unit and d.tenant_id=p_tenant and t.descendant=mu.unit))
       or ((r.rule->'scopes') ? 'peers' and exists(select 1 from public.wm_departments d join public.wm_departments s on s.parent_department_id=d.parent_department_id and s.id<>d.id and s.tenant_id=p_tenant join tree t on t.ancestor=s.id where d.id=au.unit and d.tenant_id=p_tenant and t.descendant=mu.unit))
     ))
     or exists(select 1 from jsonb_array_elements_text(coalesce(r.rule->'target_units','[]'::jsonb)) u(id) where
         (mu.unit::text=u.id or (coalesce((r.rule->>'include_children')::boolean,false) and exists(select 1 from tree t where t.ancestor::text=u.id and t.descendant=mu.unit))))
   ))
 )
 )
 select m.id from members m cross join actor a
 where m.id=a.id or (
 not exists(select 1 from matched x where x.id=m.id and x.effect='deny')
 and (a.role='owner' or wm_private.manager_covers(p_tenant,a.id,m.id)
 or exists(select 1 from matched x where x.id=m.id and x.effect='allow')))
$$;
revoke all on function wm_private.schedule_visibility_members(uuid,uuid,jsonb) from public,anon,authenticated;

create or replace function public.wm_get_schedule_visibility(p_tenant uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare c wm_private.schedule_visibility_config%rowtype;
begin
 if auth.uid() is null or coalesce(wm_private.my_role(p_tenant) not in ('owner','hr'),true) then raise exception '沒有班表權限設定權限' using errcode='42501';end if;
 select * into c from wm_private.schedule_visibility_config where tenant_id=p_tenant;
 return jsonb_build_object('rules',coalesce(c.rules,'[]'::jsonb),'revision',coalesce(c.revision,0),'enabled',c.tenant_id is not null);
end $$;
revoke all on function public.wm_get_schedule_visibility(uuid) from public,anon;
grant execute on function public.wm_get_schedule_visibility(uuid) to authenticated;

create or replace function public.wm_save_schedule_visibility(p_tenant uuid,p_rules jsonb,p_revision bigint)
returns jsonb language plpgsql security definer set search_path='' as $$
declare r jsonb; k text; v text; v_revision bigint; v_rules jsonb;
begin
 if auth.uid() is null or coalesce(wm_private.my_role(p_tenant) not in ('owner','hr'),true) then raise exception '沒有班表權限設定權限' using errcode='42501';end if;
 if p_rules is null or jsonb_typeof(p_rules)<>'array' then raise exception '規則格式無效';end if;
 if jsonb_array_length(p_rules)>200 or octet_length(p_rules::text)>100000 then raise exception '規則數量或大小超過限制';end if;
 for r in select value from jsonb_array_elements(p_rules) loop
  if jsonb_typeof(r)<>'object' or coalesce(r->>'effect','') not in ('allow','deny') or coalesce(jsonb_typeof(r->'scopes'),'')<>'array' or coalesce(jsonb_typeof(r->'target_units'),'')<>'array' or coalesce(jsonb_typeof(r->'include_children'),'')<>'boolean' then raise exception '規則格式無效';end if;
  if coalesce(r->>'actor_title','')='' and coalesce(r->>'actor_member','')='' and coalesce(r->>'actor_unit','')='' then raise exception '請指定適用職位、單位或人員';end if;
  if jsonb_array_length(r->'scopes')=0 and jsonb_array_length(r->'target_units')=0 then raise exception '請選擇可見範圍';end if;
  if exists(select 1 from jsonb_array_elements_text(r->'scopes') x where x not in ('self','unit','children','parent','peers','direct','reports','managed','superior','company')) then raise exception '未知可見範圍';end if;
  foreach k in array array['actor_title','target_title'] loop
   v:=coalesce(r->>k,'');if char_length(v)>80 then raise exception '職位長度不符';end if;
  end loop;
  foreach k in array array['actor_member','target_member'] loop
   v:=coalesce(r->>k,'');if v<>'' and not exists(select 1 from public.wm_members where tenant_id=p_tenant and id::text=v) then raise exception '指定人員不存在於本企業';end if;
  end loop;
  v:=coalesce(r->>'actor_unit','');if v<>'' and not exists(select 1 from public.wm_departments where tenant_id=p_tenant and id::text=v) then raise exception '指定組織不存在於本企業';end if;
  if exists(select 1 from jsonb_array_elements_text(r->'target_units') x where not exists(select 1 from public.wm_departments d where d.tenant_id=p_tenant and d.id::text=x)) then raise exception '目標組織不存在於本企業';end if;
 end loop;
 perform 1 from public.wm_tenants where id=p_tenant for update;
 select revision into v_revision from wm_private.schedule_visibility_config where tenant_id=p_tenant;
 if p_revision is distinct from coalesce(v_revision,0) then raise exception '權限已被其他管理者更新，請重新載入';end if;
 v_revision:=coalesce(v_revision,0)+1;
 insert into wm_private.schedule_visibility_config(tenant_id,rules,revision,updated_by) values(p_tenant,p_rules,v_revision,auth.uid())
 on conflict(tenant_id) do update set rules=excluded.rules,revision=excluded.revision,updated_by=excluded.updated_by,updated_at=now();
 insert into wm_private.schedule_visibility_history(tenant_id,revision,rules,updated_by) values(p_tenant,v_revision,p_rules,auth.uid());
 return jsonb_build_object('rules',p_rules,'revision',v_revision,'enabled',true);
end $$;
revoke all on function public.wm_save_schedule_visibility(uuid,jsonb,bigint) from public,anon;
grant execute on function public.wm_save_schedule_visibility(uuid,jsonb,bigint) to authenticated;

create or replace function public.wm_preview_schedule_visibility(p_tenant uuid,p_member uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare r jsonb;
begin
 if auth.uid() is null or coalesce(wm_private.my_role(p_tenant) not in ('owner','hr'),true) then raise exception '沒有班表權限設定權限' using errcode='42501';end if;
 if not exists(select 1 from public.wm_members where tenant_id=p_tenant and id=p_member and status='active') then raise exception '人員不存在';end if;
 select rules into r from wm_private.schedule_visibility_config where tenant_id=p_tenant;
 if r is null then raise exception '請先儲存並啟用新規則';end if;
 return coalesce((select jsonb_agg(jsonb_build_object('id',m.id,'name',m.display_name,'job_title',m.job_title,'department',d.name) order by m.display_name) from wm_private.schedule_visibility_members(p_tenant,p_member,r) v join public.wm_members m on m.id=v.member_id and m.tenant_id=p_tenant left join public.wm_departments d on d.id=m.department_id and d.tenant_id=p_tenant),'[]'::jsonb);
end $$;
revoke all on function public.wm_preview_schedule_visibility(uuid,uuid) from public,anon;
grant execute on function public.wm_preview_schedule_visibility(uuid,uuid) to authenticated;

CREATE OR REPLACE FUNCTION public.wm_employee_schedule(p_tenant uuid, p_week date, p_view text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_member public.wm_members%rowtype; v_scope integer; v_target integer; v_chain uuid[]; v_depth integer; v_root uuid; v_roots uuid[]:='{}'::uuid[]; v_unit uuid; v_parent uuid; v_label text; v_rows jsonb; v_rules jsonb;
begin
 if auth.uid() is null then raise exception '請先登入' using errcode='42501';end if;
 select * into v_member from public.wm_members where tenant_id=p_tenant and user_id=auth.uid() and status='active' order by id limit 1;
 if not found then raise exception '非本企業在職員工' using errcode='42501';end if;
 if p_week is null or p_week not between date '2000-01-01' and date '2150-12-31' or p_view is null or p_view not in ('mine','org') then raise exception '班表查詢參數無效';end if;
 select rules into v_rules from wm_private.schedule_visibility_config where tenant_id=p_tenant;
 if p_view='org' and v_rules is not null then
  select coalesce(jsonb_agg(jsonb_build_object('member_id',m.id,'name',m.display_name,'department',d.name,'branch',b.name,'starts_at',s.starts_at,'ends_at',s.ends_at) order by m.display_name,m.id,s.starts_at),'[]'::jsonb) into v_rows
  from wm_private.schedule_visibility_members(p_tenant,v_member.id,v_rules) v
  join public.wm_members m on m.id=v.member_id and m.tenant_id=p_tenant
  join public.wm_shifts s on s.member_id=m.id and s.tenant_id=p_tenant and s.status='published'
  left join public.wm_departments d on d.id=m.department_id and d.tenant_id=p_tenant
  left join public.wm_branches b on b.id=s.branch_id and b.tenant_id=p_tenant
  where s.starts_at<((p_week+7)::timestamp at time zone 'Asia/Taipei') and s.ends_at>(p_week::timestamp at time zone 'Asia/Taipei');
  return jsonb_build_object('scope',0,'label','職位與組織可見權限','rows',v_rows);
 end if;
 v_scope:=coalesce((select org_schedule_scope from public.wm_attendance_rules where tenant_id=p_tenant),0);
 select org_schedule_level into v_target from public.wm_attendance_rules where tenant_id=p_tenant;
 if p_view='mine' then v_scope:=-2;v_target:=null;end if;
 if v_target is not null then v_scope:=v_target;end if;
 if v_scope>=0 then
  for v_unit in select distinct x from unnest(array_prepend(v_member.department_id,v_member.org_secondary_unit_ids)) x where x is not null loop
   with recursive chain(id,parent_id,distance,path) as (
    select d.id,d.parent_department_id,1,array[d.id] from public.wm_departments d where d.tenant_id=p_tenant and d.id=v_unit
    union all
    select d.id,d.parent_department_id,c.distance+1,c.path||d.id from chain c join public.wm_departments d on d.id=c.parent_id and d.tenant_id=p_tenant where not d.id=any(c.path)
   ) select array_agg(id order by distance desc),count(*)::integer into v_chain,v_depth from chain;
   v_root:=null;
   if v_target is not null and v_target>0 then
    if v_depth>=v_target then v_root:=v_chain[v_target];end if;
   else v_root:=v_chain[greatest(1,v_depth-v_scope)];end if;
   if v_root is not null and not v_root=any(v_roots) then v_roots:=array_append(v_roots,v_root);end if;
  end loop;
 end if;
 if v_scope=-1 then v_label:='全企業';
 elsif cardinality(v_roots)>0 then select string_agg(name,' / ' order by name) into v_label from public.wm_departments where id=any(v_roots) and tenant_id=p_tenant;
 else v_label:='僅本人';end if;
 with recursive units(id) as (
  select unnest(v_roots)
  union select d.id from public.wm_departments d join units u on d.parent_department_id=u.id where d.tenant_id=p_tenant
 ), visible as (
  select m.id,m.display_name,m.department_id from public.wm_members m where m.tenant_id=p_tenant and m.status='active'
  and (m.id=v_member.id or v_scope=-1 or m.department_id in (select id from units) or exists(select 1 from unnest(m.org_secondary_unit_ids) su where su in(select id from units)))
 )
 select coalesce(jsonb_agg(jsonb_build_object('member_id',v.id,'name',v.display_name,'department',d.name,'branch',b.name,'starts_at',s.starts_at,'ends_at',s.ends_at) order by v.display_name,v.id,s.starts_at),'[]'::jsonb) into v_rows
 from visible v join public.wm_shifts s on s.member_id=v.id and s.tenant_id=p_tenant and s.status='published'
 left join public.wm_departments d on d.id=v.department_id and d.tenant_id=p_tenant
 left join public.wm_branches b on b.id=s.branch_id and b.tenant_id=p_tenant
 where s.starts_at<((p_week+7)::timestamp at time zone 'Asia/Taipei') and s.ends_at>(p_week::timestamp at time zone 'Asia/Taipei');
 return jsonb_build_object('scope',v_scope,'label',v_label,'rows',v_rows);
end $function$
;
revoke all on function public.wm_employee_schedule(uuid,date,text) from public,anon;
grant execute on function public.wm_employee_schedule(uuid,date,text) to authenticated;
