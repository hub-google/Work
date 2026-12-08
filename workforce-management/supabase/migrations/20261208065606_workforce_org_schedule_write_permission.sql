alter table public.wm_members add column if not exists org_schedule_write_enabled boolean not null default true;
grant select(org_schedule_write_enabled) on public.wm_members to authenticated;

create or replace function wm_private.can_edit_schedule(p_tenant uuid,p_member uuid)
returns boolean language sql stable security definer set search_path to '' as $$
 select exists(select 1 from public.wm_members a where a.tenant_id=p_tenant and a.user_id=auth.uid() and a.status='active' and
 (a.role in ('owner','hr') or (a.role='manager' and a.org_schedule_write_enabled and (p_member is null or p_member=a.id or wm_private.manager_covers(p_tenant,a.id,p_member)))));
$$;
revoke all on function wm_private.can_edit_schedule(uuid,uuid) from public,anon;
grant execute on function wm_private.can_edit_schedule(uuid,uuid) to authenticated;

create or replace function wm_private.guard_schedule_write()
returns trigger language plpgsql security definer set search_path to '' as $$
declare req text:=current_setting('wm.approved_swap_request',true);r public.wm_requests%rowtype;
begin
 if auth.uid() is null then return coalesce(new,old);end if;
 -- A verified, accepted swap is its own approval operation, not general schedule-edit authority.
 if tg_op='UPDATE' and coalesce(req,'')~'^[0-9a-fA-F-]{36}$' and old.member_id<>new.member_id and
 (to_jsonb(old)-'member_id'-'updated_at')=(to_jsonb(new)-'member_id'-'updated_at') then
  select * into r from public.wm_requests where id=req::uuid and tenant_id=old.tenant_id and kind='swap' and status='pending' and target_accepted_at is not null;
  if found and ((old.id=r.source_shift_id and old.member_id=r.member_id and new.member_id=r.target_member_id) or (old.id=r.target_shift_id and old.member_id=r.target_member_id and new.member_id=r.member_id))
  and wm_private.can_approve_kind(r.tenant_id,r.member_id,'swap') and wm_private.can_approve_kind(r.tenant_id,r.target_member_id,'swap') then return new;end if;
 end if;
 if tg_op<>'INSERT' and not wm_private.can_edit_schedule(old.tenant_id,old.member_id) then raise exception '沒有該員工的排班修改權限' using errcode='42501';end if;
 if tg_op<>'DELETE' and not wm_private.can_edit_schedule(new.tenant_id,new.member_id) then raise exception '沒有該員工的排班修改權限' using errcode='42501';end if;
 return coalesce(new,old);
end $$;
revoke all on function wm_private.guard_schedule_write() from public,anon,authenticated;
drop trigger if exists wm_schedule_write_guard on public.wm_shifts;
create trigger wm_schedule_write_guard before insert or update or delete on public.wm_shifts for each row execute function wm_private.guard_schedule_write();
-- Preserve existing published schedules and SELECT access; protect configuration writes too.
drop policy if exists wm_shift_templates_manage on public.wm_shift_templates;
create policy wm_shift_templates_manage on public.wm_shift_templates for all to authenticated using(wm_private.can_edit_schedule(tenant_id,null)) with check(wm_private.can_edit_schedule(tenant_id,null));
drop policy if exists wm_requirements_manage on public.wm_staffing_requirements;
create policy wm_requirements_manage on public.wm_staffing_requirements for all to authenticated using(wm_private.can_edit_schedule(tenant_id,null)) with check(wm_private.can_edit_schedule(tenant_id,null));

create or replace function public.wm_org_set_member_v2(p_member uuid,p_role text,p_reports_to uuid,p_job_title text,p_department uuid,p_units uuid[],p_review boolean,p_secondary uuid[],p_kinds text[],p_schedule_write boolean)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare result jsonb;
begin
 if p_schedule_write is null then raise exception '排班修改權限格式無效';end if;
 result:=public.wm_org_set_member_extended(p_member,p_role,p_reports_to,p_job_title,p_department,p_units,p_review,p_secondary,p_kinds);
 update public.wm_members set org_schedule_write_enabled=case when p_role='manager' then p_schedule_write else true end where id=p_member;
 return result;
end $$;
create or replace function public.wm_org_invite_v2(p_tenant uuid,p_email text,p_name text,p_role text,p_reports_to uuid,p_job_title text,p_branch uuid,p_department uuid,p_units uuid[],p_review boolean,p_secondary uuid[],p_kinds text[],p_schedule_write boolean)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare result jsonb;
begin
 if p_schedule_write is null then raise exception '排班修改權限格式無效';end if;
 result:=public.wm_org_invite_extended(p_tenant,p_email,p_name,p_role,p_reports_to,p_job_title,p_branch,p_department,p_units,p_review,p_secondary,p_kinds);
 update public.wm_members set org_schedule_write_enabled=case when p_role='manager' then p_schedule_write else true end where tenant_id=p_tenant and id=(result->>'member_id')::uuid;
 return result;
end $$;
revoke all on function public.wm_org_set_member_v2(uuid,text,uuid,text,uuid,uuid[],boolean,uuid[],text[],boolean),public.wm_org_invite_v2(uuid,text,text,text,uuid,text,uuid,uuid,uuid[],boolean,uuid[],text[],boolean) from public,anon;
grant execute on function public.wm_org_set_member_v2(uuid,text,uuid,text,uuid,uuid[],boolean,uuid[],text[],boolean),public.wm_org_invite_v2(uuid,text,text,text,uuid,text,uuid,uuid,uuid[],boolean,uuid[],text[],boolean) to authenticated;
CREATE OR REPLACE FUNCTION wm_private.org_record(p_entity text, p_row jsonb)
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
 select case p_entity
 when 'unit' then jsonb_build_object('id',p_row->'id','name',p_row->'name','branch_id',p_row->'branch_id','parent_department_id',p_row->'parent_department_id','cross_location',coalesce(p_row->'cross_location','false'::jsonb))
 when 'member' then jsonb_build_object('id',p_row->'id','display_name',p_row->'display_name','employee_code',p_row->'employee_code','branch_id',p_row->'branch_id','role',p_row->'role','status',p_row->'status','job_title',p_row->'job_title','reports_to',p_row->'reports_to','department_id',p_row->'department_id','org_secondary_unit_ids',p_row->'org_secondary_unit_ids','org_managed_unit_ids',p_row->'org_managed_unit_ids','org_review_enabled',p_row->'org_review_enabled','org_review_kinds',p_row->'org_review_kinds','org_schedule_write_enabled',p_row->'org_schedule_write_enabled')
 else jsonb_build_object('org_level_names',p_row->'org_level_names','org_schedule_level',p_row->'org_schedule_level','org_schedule_scope',p_row->'org_schedule_scope') end;
$function$
;
CREATE OR REPLACE FUNCTION wm_private.org_import_merge(p_tenant uuid, p_payload jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare u jsonb;m jsonb;v_units jsonb:=coalesce(p_payload->'units','[]'::jsonb);v_members jsonb:=coalesce(p_payload->'members','[]'::jsonb);v_levels jsonb:=p_payload->'levels';v_id uuid;v_parent uuid;v_branch uuid;v_old public.wm_members%rowtype;v_names text[];v_target integer;v_done uuid[]:='{}';v_progress boolean;v_n integer:=0;v_count integer:=0;
begin
 if auth.uid() is null or coalesce(wm_private.my_role(p_tenant) not in ('owner','hr'),true) then raise exception '沒有批次組織設定權限' using errcode='42501';end if;
 if p_payload is null or p_payload->>'format' is distinct from 'work-org-v1' or (p_payload->>'tenant_id')::uuid is distinct from p_tenant or octet_length(p_payload::text)>3000000 or jsonb_typeof(v_units)<>'array' or jsonb_typeof(v_members)<>'array' then raise exception '匯入格式或企業不符';end if;
 if jsonb_array_length(v_units)>2000 or jsonb_array_length(v_members)>10000 then raise exception '單次匯入資料過多';end if;
 if (select count(distinct x->>'id') from jsonb_array_elements(v_units) x)<>jsonb_array_length(v_units) or (select count(distinct x->>'id') from jsonb_array_elements(v_members) x)<>jsonb_array_length(v_members) then raise exception '匯入 ID 不可重複或缺漏';end if;
 perform 1 from public.wm_tenants where id=p_tenant for update;
 if jsonb_typeof(v_levels->'org_level_names')='array' then
  select coalesce(array_agg(x),'{}'::text[]) into v_names from jsonb_array_elements_text(v_levels->'org_level_names') x;
  v_target:=coalesce((v_levels->>'org_schedule_level')::integer,0);
  if cardinality(v_names)>=wm_private.org_tree_depth(p_tenant) then perform public.wm_save_org_levels(p_tenant,v_names,v_target);end if;
 end if;
 -- Parent-first traversal, including newly introduced UUIDs. Existing parents not in this file are allowed.
 while cardinality(v_done)<jsonb_array_length(v_units) loop
  v_progress:=false;
  for u in select * from jsonb_array_elements(v_units) loop
   v_id:=(u->>'id')::uuid;v_parent:=nullif(u->>'parent_department_id','')::uuid;v_branch:=(u->>'branch_id')::uuid;
   if v_id=any(v_done) then continue;end if;
   if v_parent is not null and exists(select 1 from jsonb_array_elements(v_units) z where (z->>'id')::uuid=v_parent) and not v_parent=any(v_done) then continue;end if;
   if v_id is null or char_length(btrim(coalesce(u->>'name',''))) not between 1 and 60 or not exists(select 1 from public.wm_branches where tenant_id=p_tenant and id=v_branch) then raise exception '組織單位資料無效';end if;
   if exists(select 1 from public.wm_departments where id=v_id and tenant_id<>p_tenant) then raise exception '組織單位不屬於本企業';end if;
   if exists(select 1 from public.wm_departments where id=v_id and tenant_id=p_tenant) then
    perform public.wm_org_save_unit(p_tenant,v_id,u->>'name',v_branch,v_parent,coalesce((u->>'cross_location')::boolean,false));
   else
    insert into public.wm_departments(id,tenant_id,name,branch_id,parent_department_id,cross_location) values(v_id,p_tenant,btrim(u->>'name'),v_branch,v_parent,coalesce((u->>'cross_location')::boolean,false));
   end if;
   v_done:=array_append(v_done,v_id);v_progress:=true;v_n:=v_n+1;
  end loop;
  if not v_progress then raise exception '匯入組織含循環或無效上級';end if;
 end loop;
 if v_names is not null then perform public.wm_save_org_levels(p_tenant,v_names,v_target);end if;
 for m in select * from jsonb_array_elements(v_members) loop
  select * into v_old from public.wm_members where tenant_id=p_tenant and id=(m->>'id')::uuid;
  if not found then raise exception '找不到本企業員工：%',m->>'id';end if;
  if v_old.role='owner' then continue;end if;
  if wm_private.my_role(p_tenant)='hr' and v_old.role='hr' then continue;end if;
  -- No status, identity, branch or payroll fields are modified by organization import.
  perform public.wm_org_set_member_v2(v_old.id,
   coalesce(m->>'role',v_old.role),
   case when m?'reports_to' then nullif(m->>'reports_to','')::uuid else v_old.reports_to end,
   coalesce(m->>'job_title',v_old.job_title,''),
   case when m?'department_id' then nullif(m->>'department_id','')::uuid else v_old.department_id end,
   case when jsonb_typeof(m->'org_managed_unit_ids')='array' then array(select x::uuid from jsonb_array_elements_text(m->'org_managed_unit_ids') x) when m?'org_managed_unit_ids' then null else v_old.org_managed_unit_ids end,
   coalesce((m->>'org_review_enabled')::boolean,v_old.org_review_enabled),
   case when jsonb_typeof(m->'org_secondary_unit_ids')='array' then array(select x::uuid from jsonb_array_elements_text(m->'org_secondary_unit_ids') x) else v_old.org_secondary_unit_ids end,
   case when jsonb_typeof(m->'org_review_kinds')='array' then array(select x from jsonb_array_elements_text(m->'org_review_kinds') x) else v_old.org_review_kinds end,
   coalesce((m->>'org_schedule_write_enabled')::boolean,v_old.org_schedule_write_enabled));
  v_count:=v_count+1;
 end loop;
 return jsonb_build_object('units',v_n,'members',v_count);
end $function$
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
 if not wm_private.can_approve_kind(r.tenant_id,r.member_id,'swap') then raise exception '沒有此換班申請的審核權限' using errcode='42501';end if;
 if p_approved and not wm_private.can_approve_kind(r.tenant_id,r.target_member_id,'swap') then raise exception '核准換班必須同時具有雙方員工的審核權限' using errcode='42501';end if;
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
  perform set_config('wm.approved_swap_request',r.id::text,true);
  update public.wm_shifts set member_id=b.member_id,updated_at=clock_timestamp() where id=a.id;
  update public.wm_shifts set member_id=a.member_id,updated_at=clock_timestamp() where id=b.id;
  perform set_config('wm.approved_swap_request','',true);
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
