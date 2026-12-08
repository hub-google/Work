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
 if v_scope=-1 or (p_view='org' and v_member.role='owner') then v_label:='全企業';
 elsif cardinality(v_roots)>0 then select string_agg(name,' / ' order by name) into v_label from public.wm_departments where id=any(v_roots) and tenant_id=p_tenant;
 else v_label:='僅本人';end if;
 if p_view='org' and v_member.role='manager' and v_scope<>-1 then v_label:=v_label||' ＋ 管理範圍';end if;
 with recursive units(id) as (
  select unnest(v_roots)
  union select d.id from public.wm_departments d join units u on d.parent_department_id=u.id where d.tenant_id=p_tenant
 ), visible as (
  select m.id,m.display_name,m.department_id from public.wm_members m where m.tenant_id=p_tenant and m.status='active'
  and (m.id=v_member.id or v_scope=-1 or (p_view='org' and (v_member.role='owner' or wm_private.manager_covers(p_tenant,v_member.id,m.id))) or m.department_id in (select id from units) or exists(select 1 from unnest(m.org_secondary_unit_ids) su where su in(select id from units)))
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
