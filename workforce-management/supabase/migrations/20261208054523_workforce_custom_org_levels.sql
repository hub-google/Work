-- Named organization levels are ordered from highest to lowest. Null names preserve the old relative-scope setting until the enterprise saves its own configuration.
alter table public.wm_attendance_rules add column if not exists org_level_names text[];
alter table public.wm_attendance_rules add column if not exists org_schedule_level integer;

create or replace function wm_private.org_tree_depth(p_tenant uuid)
returns integer language sql stable security definer set search_path to '' as $$
 with recursive tree(id,depth,path) as (
  select d.id,1,array[d.id] from public.wm_departments d where d.tenant_id=p_tenant and d.parent_department_id is null
  union all
  select d.id,t.depth+1,t.path||d.id from tree t join public.wm_departments d on d.parent_department_id=t.id and d.tenant_id=p_tenant where not d.id=any(t.path)
 ) select coalesce(max(depth),0) from tree;
$$;
revoke all on function wm_private.org_tree_depth(uuid) from public,anon,authenticated;

create or replace function public.wm_save_org_levels(p_tenant uuid,p_levels text[],p_target integer)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare v_names text[]; v_count integer;
begin
 if auth.uid() is null or coalesce(wm_private.my_role(p_tenant) not in ('owner','hr'),true) then raise exception '只有企業負責人或人資可以設定組織層級' using errcode='42501';end if;
 if p_levels is null or coalesce(array_ndims(p_levels),1)<>1 then raise exception '組織層級格式無效';end if;
 if exists(select 1 from unnest(p_levels) n where n is null or char_length(btrim(n)) not between 1 and 60) then raise exception '每個層級名稱須為 1 至 60 字';end if;
 select coalesce(array_agg(btrim(n) order by i),'{}'::text[]) into v_names from unnest(p_levels) with ordinality as u(n,i);
 v_count:=cardinality(v_names);
 if (select count(distinct lower(n)) from unnest(v_names) n)<>v_count then raise exception '層級名稱不可重複';end if;
 if p_target is null or p_target< -2 or p_target>v_count then raise exception '班表範圍無效';end if;
 perform 1 from public.wm_tenants where id=p_tenant for update;
 if v_count<wm_private.org_tree_depth(p_tenant) then raise exception '仍有組織單位使用這些層級，請先調整其上級單位';end if;
 insert into public.wm_attendance_rules(tenant_id,org_level_names,org_schedule_level,org_schedule_scope)
 values(p_tenant,v_names,p_target,least(0,p_target))
 on conflict(tenant_id) do update set org_level_names=excluded.org_level_names,org_schedule_level=excluded.org_schedule_level,org_schedule_scope=excluded.org_schedule_scope,updated_at=clock_timestamp();
 return jsonb_build_object('levels',v_names,'target',p_target);
end $$;
revoke all on function public.wm_save_org_levels(uuid,text[],integer) from public,anon;
grant execute on function public.wm_save_org_levels(uuid,text[],integer) to authenticated;

-- Serialize unit changes with level configuration and reject trees deeper than the saved definition.
create or replace function wm_private.lock_org_levels()
returns trigger language plpgsql security definer set search_path to '' as $$
begin
 perform 1 from public.wm_tenants where id=new.tenant_id for update;
 return new;
end $$;
revoke all on function wm_private.lock_org_levels() from public,anon,authenticated;
drop trigger if exists wm_00_lock_org_levels on public.wm_departments;
create trigger wm_00_lock_org_levels before insert or update of parent_department_id,tenant_id on public.wm_departments for each row execute function wm_private.lock_org_levels();

create or replace function wm_private.guard_org_level_depth()
returns trigger language plpgsql security definer set search_path to '' as $$
declare v_names text[];
begin
 select org_level_names into v_names from public.wm_attendance_rules where tenant_id=new.tenant_id;
 if v_names is not null and cardinality(v_names)<wm_private.org_tree_depth(new.tenant_id) then
  raise exception '請先在組織層級設定增加所需層級';
 end if;
 return new;
end $$;
revoke all on function wm_private.guard_org_level_depth() from public,anon,authenticated;
drop trigger if exists wm_org_level_depth_guard on public.wm_departments;
create trigger wm_org_level_depth_guard after insert or update of parent_department_id,tenant_id on public.wm_departments for each row execute function wm_private.guard_org_level_depth();

-- Keep the former relative-scope RPC compatible, but it must not override named-level configuration.
create or replace function public.wm_set_org_schedule_scope(p_tenant uuid,p_scope integer)
returns jsonb language plpgsql security definer set search_path to '' as $$
begin
 if auth.uid() is null or coalesce(wm_private.my_role(p_tenant) not in ('owner','hr'),true) then raise exception '只有企業負責人或人資可以設定班表範圍' using errcode='42501';end if;
 if p_scope is null or p_scope not between -2 and 10 then raise exception '班表範圍無效';end if;
 perform 1 from public.wm_tenants where id=p_tenant for update;
 if exists(select 1 from public.wm_attendance_rules where tenant_id=p_tenant and org_level_names is not null) then raise exception '請使用新版組織層級設定';end if;
 insert into public.wm_attendance_rules(tenant_id,org_schedule_scope) values(p_tenant,p_scope)
 on conflict(tenant_id) do update set org_schedule_scope=excluded.org_schedule_scope,updated_at=clock_timestamp();
 return jsonb_build_object('scope',p_scope);
end $$;
revoke all on function public.wm_set_org_schedule_scope(uuid,integer) from public,anon;
grant execute on function public.wm_set_org_schedule_scope(uuid,integer) to authenticated;

create or replace function public.wm_employee_schedule(p_tenant uuid,p_week date,p_view text)
returns jsonb language plpgsql stable security definer set search_path to '' as $$
declare v_member public.wm_members%rowtype; v_scope integer; v_target integer; v_chain uuid[]; v_depth integer; v_root uuid; v_parent uuid; v_label text; v_rows jsonb;
begin
 if auth.uid() is null then raise exception '請先登入' using errcode='42501';end if;
 select * into v_member from public.wm_members where tenant_id=p_tenant and user_id=auth.uid() and status='active' order by id limit 1;
 if not found then raise exception '非本企業在職員工' using errcode='42501';end if;
 if p_week is null or p_week not between date '2000-01-01' and date '2150-12-31' or p_view is null or p_view not in ('mine','org') then raise exception '班表查詢參數無效';end if;
 v_scope:=coalesce((select org_schedule_scope from public.wm_attendance_rules where tenant_id=p_tenant),0);
 select org_schedule_level into v_target from public.wm_attendance_rules where tenant_id=p_tenant;
 if p_view='mine' then v_scope:=-2;v_target:=null;end if;
 if v_target is not null then
  v_scope:=v_target;
  if v_target>0 then
   with recursive chain(id,parent_id,distance,path) as (
    select d.id,d.parent_department_id,1,array[d.id] from public.wm_departments d where d.tenant_id=p_tenant and d.id=v_member.department_id
    union all
    select d.id,d.parent_department_id,c.distance+1,c.path||d.id from chain c join public.wm_departments d on d.id=c.parent_id and d.tenant_id=p_tenant where not d.id=any(c.path)
   ) select array_agg(id order by distance desc),count(*)::integer into v_chain,v_depth from chain;
   -- If the employee has no ancestor at the selected level, fail closed to self.
   if v_depth>=v_target then v_root:=v_chain[v_target];end if;
  elsif v_target=0 then
   select id into v_root from public.wm_departments where tenant_id=p_tenant and id=v_member.department_id;
  end if;
 elsif v_scope>=0 then
  select id into v_root from public.wm_departments where tenant_id=p_tenant and id=v_member.department_id;
  for i in 1..v_scope loop
   select parent_department_id into v_parent from public.wm_departments where tenant_id=p_tenant and id=v_root;
   exit when v_parent is null;v_root:=v_parent;
  end loop;
 end if;
 if v_scope=-1 then v_label:='全企業';
 elsif v_root is not null then select name into v_label from public.wm_departments where id=v_root and tenant_id=p_tenant;
 else v_label:='僅本人';end if;
 with recursive units(id) as (
  select v_root where v_root is not null
  union select d.id from public.wm_departments d join units u on d.parent_department_id=u.id where d.tenant_id=p_tenant
 ), visible as (
  select m.id,m.display_name,m.department_id from public.wm_members m where m.tenant_id=p_tenant and m.status='active'
  and (m.id=v_member.id or v_scope=-1 or m.department_id in (select id from units))
 )
 select coalesce(jsonb_agg(jsonb_build_object('member_id',v.id,'name',v.display_name,'department',d.name,'branch',b.name,'starts_at',s.starts_at,'ends_at',s.ends_at) order by v.display_name,v.id,s.starts_at),'[]'::jsonb) into v_rows
 from visible v join public.wm_shifts s on s.member_id=v.id and s.tenant_id=p_tenant and s.status='published'
 left join public.wm_departments d on d.id=v.department_id and d.tenant_id=p_tenant
 left join public.wm_branches b on b.id=s.branch_id and b.tenant_id=p_tenant
 where s.starts_at<((p_week+7)::timestamp at time zone 'Asia/Taipei') and s.ends_at>(p_week::timestamp at time zone 'Asia/Taipei');
 return jsonb_build_object('scope',v_scope,'label',v_label,'rows',v_rows);
end $$;
revoke all on function public.wm_employee_schedule(uuid,date,text) from public,anon;
grant execute on function public.wm_employee_schedule(uuid,date,text) to authenticated;
