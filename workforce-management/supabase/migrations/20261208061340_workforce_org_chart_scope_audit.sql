CREATE OR REPLACE FUNCTION wm_private.manager_covers(p_tenant uuid, p_actor_member uuid, p_target uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 with recursive actor as (
  select m.id,m.org_managed_unit_ids from public.wm_members m
  where m.id=p_actor_member and m.tenant_id=p_tenant and m.status='active' and m.role='manager'
 ), units(id) as (
  select d.id from public.wm_departments d,actor a
  where d.tenant_id=p_tenant and d.id=any(a.org_managed_unit_ids)
  union select d.id from public.wm_departments d join units u on d.parent_department_id=u.id where d.tenant_id=p_tenant
 ), legacy(id) as (
  select id from actor where org_managed_unit_ids is null
  union select m.id from public.wm_members m join legacy l on m.reports_to=l.id where m.tenant_id=p_tenant and m.status='active'
 )
 select p_target is distinct from p_actor_member and exists(
  select 1 from public.wm_members m where m.tenant_id=p_tenant and m.id=p_target and m.status='active'
  and (m.id in(select id from legacy) or (m.role in ('employee','manager') and m.department_id in(select id from units)))
 );
$function$
;
CREATE OR REPLACE FUNCTION public.wm_review_swap(p_request uuid, p_approved boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare r public.wm_requests%rowtype;a public.wm_shifts%rowtype;b public.wm_shifts%rowtype;
begin
 if auth.uid() is null then raise exception '請先登入';end if;
 select * into r from public.wm_requests where id=p_request for update;
 if not found or r.kind<>'swap' or r.status<>'pending' or not wm_private.can_manage(r.tenant_id) then
  raise exception '沒有此換班申請的審核權限' using errcode='42501';end if;
 if p_approved is null then raise exception '缺少審核結果';end if;
 if not wm_private.can_approve_member(r.tenant_id,r.member_id) then raise exception '沒有此換班申請的審核權限' using errcode='42501';end if;
 if p_approved and not wm_private.can_approve_member(r.tenant_id,r.target_member_id) then raise exception '核准換班必須同時具有雙方員工的審核權限' using errcode='42501';end if;
 if p_approved then
  if r.target_accepted_at is null then raise exception '被交換員工尚未同意';end if;
  -- lock both shifts with a fixed order, preventing simultaneous exchange races
  perform 1 from public.wm_shifts where id in(r.source_shift_id,r.target_shift_id) order by id for update;
  select * into a from public.wm_shifts where id=r.source_shift_id;
  select * into b from public.wm_shifts where id=r.target_shift_id;
  if a.id is null or b.id is null or a.tenant_id<>r.tenant_id or b.tenant_id<>r.tenant_id
    or a.member_id<>r.member_id or b.member_id<>r.target_member_id
    or a.status<>'published' or b.status<>'published' then raise exception '班表已變更，請重新申請';end if;
  if exists(select 1 from public.wm_shifts x where x.tenant_id=r.tenant_id and x.id<>b.id
   and x.member_id=b.member_id and x.status<>'cancelled'
   and tstzrange(x.starts_at,x.ends_at,'[)')&&tstzrange(a.starts_at,a.ends_at,'[)')) or
    exists(select 1 from public.wm_shifts x where x.tenant_id=r.tenant_id and x.id<>a.id
   and x.member_id=a.member_id and x.status<>'cancelled'
   and tstzrange(x.starts_at,x.ends_at,'[)')&&tstzrange(b.starts_at,b.ends_at,'[)'))
  then raise exception '換班後與其他班表時間衝突';end if;
  perform set_config('wm.swap_source',a.id::text,true);
  perform set_config('wm.swap_target',b.id::text,true);
  update public.wm_shifts set member_id=b.member_id,updated_at=clock_timestamp() where id=a.id;
  update public.wm_shifts set member_id=a.member_id,updated_at=clock_timestamp() where id=b.id;
  insert into public.wm_shift_revisions(tenant_id,shift_id,old_member_id,new_member_id,reason,actor_id)
  values(r.tenant_id,a.id,a.member_id,b.member_id,'已核准換班',auth.uid()),
        (r.tenant_id,b.id,b.member_id,a.member_id,'已核准換班',auth.uid());
 end if;
 update public.wm_requests set status=case when p_approved then 'approved' else 'rejected' end,
   reviewer_id=auth.uid(),decided_at=clock_timestamp(),
   decision_note=case when p_approved then '雙方同意，班表已交換' else '主管未核准換班' end
   where id=p_request;
 insert into public.wm_request_actions(tenant_id,request_id,actor_id,action)
 values(r.tenant_id,p_request,auth.uid(),case when p_approved then 'swap_approved' else 'swap_rejected' end);
 return jsonb_build_object('id',p_request,'approved',p_approved);
end $function$
;
create or replace function wm_private.audit_org_manager_grants()
returns trigger language plpgsql security definer set search_path to '' as $$
begin
 if auth.uid() is not null and (new.org_managed_unit_ids is distinct from old.org_managed_unit_ids or new.org_review_enabled is distinct from old.org_review_enabled) then
  insert into public.wm_org_role_audit(tenant_id,member_id,actor_id,action,old_values,new_values)
  values(new.tenant_id,new.id,auth.uid(),'manager_scope_update',jsonb_build_object('units',old.org_managed_unit_ids,'review_enabled',old.org_review_enabled),jsonb_build_object('units',new.org_managed_unit_ids,'review_enabled',new.org_review_enabled));
 end if;
 return new;
end $$;
revoke all on function wm_private.audit_org_manager_grants() from public,anon,authenticated;
drop trigger if exists wm_manager_grants_audit on public.wm_members;
create trigger wm_manager_grants_audit after update of org_managed_unit_ids,org_review_enabled,role on public.wm_members for each row execute function wm_private.audit_org_manager_grants();
