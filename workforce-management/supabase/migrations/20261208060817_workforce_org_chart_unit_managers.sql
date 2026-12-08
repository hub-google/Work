-- Explicit unit manager grants. NULL keeps legacy reporting-chain permissions;
-- an empty array explicitly grants no unit. Multiple roots are supported.
alter table public.wm_members add column if not exists org_managed_unit_ids uuid[];
alter table public.wm_members add column if not exists org_review_enabled boolean not null default true;

create or replace function wm_private.manager_covers(p_tenant uuid,p_actor_member uuid,p_target uuid)
returns boolean language sql stable security definer set search_path to '' as $$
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
  and (m.id in(select id from legacy) or m.department_id in(select id from units))
 );
$$;
revoke all on function wm_private.manager_covers(uuid,uuid,uuid) from public,anon,authenticated;

create or replace function wm_private.is_org_descendant(p_tenant uuid,p_member uuid)
returns boolean language sql stable security definer set search_path to '' as $$
 select exists(select 1 from public.wm_members a where a.tenant_id=p_tenant and a.user_id=auth.uid()
 and wm_private.manager_covers(p_tenant,a.id,p_member));
$$;
create or replace function wm_private.can_approve_member(p_tenant uuid,p_member uuid)
returns boolean language sql stable security definer set search_path to '' as $$
 select auth.uid() is not null and exists(select 1 from public.wm_members t where t.tenant_id=p_tenant and t.id=p_member and t.status='active' and t.user_id is distinct from auth.uid())
 and (coalesce(wm_private.my_role(p_tenant) in ('owner','hr'),false) or exists(
 select 1 from public.wm_members a where a.tenant_id=p_tenant and a.user_id=auth.uid() and a.org_review_enabled
 and wm_private.manager_covers(p_tenant,a.id,p_member)));
$$;
create or replace function wm_private.guard_unit_manager_grants()
returns trigger language plpgsql security definer set search_path to '' as $$
begin
 if new.role<>'manager' then new.org_managed_unit_ids:=null;new.org_review_enabled:=true;return new;end if;
 if new.org_managed_unit_ids is not null and exists(select 1 from unnest(new.org_managed_unit_ids) u where u is null or not exists(select 1 from public.wm_departments d where d.tenant_id=new.tenant_id and d.id=u)) then raise exception '管理單位必須屬於同一企業';end if;
 return new;
end $$;
revoke all on function wm_private.guard_unit_manager_grants() from public,anon,authenticated;
drop trigger if exists wm_unit_manager_grants_guard on public.wm_members;
create trigger wm_unit_manager_grants_guard before insert or update of org_managed_unit_ids,org_review_enabled,role,tenant_id on public.wm_members for each row execute function wm_private.guard_unit_manager_grants();

-- Keep the previously validated branch/department rule for legacy screens;
-- the new org chart allows an explicitly cross-location organizational unit.
alter table public.wm_departments add column if not exists cross_location boolean not null default false;
create or replace function wm_private.check_member_department()
returns trigger language plpgsql security definer set search_path to '' as $$
begin
 if new.department_id is not null and not exists(select 1 from public.wm_departments d where d.id=new.department_id and d.tenant_id=new.tenant_id and (d.branch_id=new.branch_id or d.cross_location)) then raise exception '員工的部門與分店必須一致，或使用跨據點組織單位';end if;
 return new;
end $$;

create or replace function public.wm_org_save_unit(p_tenant uuid,p_unit uuid,p_name text,p_branch uuid,p_parent uuid,p_cross_location boolean)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare v_id uuid;
begin
 if auth.uid() is null or coalesce(wm_private.my_role(p_tenant) not in ('owner','hr'),true) then raise exception '沒有組織設定權限' using errcode='42501';end if;
 if p_cross_location is null or char_length(btrim(coalesce(p_name,''))) not between 1 and 60 or not exists(select 1 from public.wm_branches where id=p_branch and tenant_id=p_tenant) then raise exception '組織單位資料無效';end if;
 perform 1 from public.wm_tenants where id=p_tenant for update;
 if p_unit is null then
  insert into public.wm_departments(tenant_id,name,branch_id,parent_department_id,cross_location) values(p_tenant,btrim(p_name),p_branch,p_parent,p_cross_location) returning id into v_id;
 else
  if not p_cross_location and exists(select 1 from public.wm_members where tenant_id=p_tenant and department_id=p_unit and branch_id is distinct from p_branch) then raise exception '仍有其他據點成員，請先調整歸屬';end if;
  update public.wm_departments set name=btrim(p_name),branch_id=p_branch,parent_department_id=p_parent,cross_location=p_cross_location where tenant_id=p_tenant and id=p_unit returning id into v_id;
  if not found then raise exception '找不到組織單位';end if;
 end if;
 return jsonb_build_object('id',v_id);
end $$;
revoke all on function public.wm_org_save_unit(uuid,uuid,text,uuid,uuid,boolean) from public,anon;
grant execute on function public.wm_org_save_unit(uuid,uuid,text,uuid,uuid,boolean) to authenticated;

create or replace function public.wm_org_delete_unit(p_tenant uuid,p_unit uuid)
returns jsonb language plpgsql security definer set search_path to '' as $$
begin
 if auth.uid() is null or coalesce(wm_private.my_role(p_tenant) not in ('owner','hr'),true) then raise exception '沒有組織設定權限' using errcode='42501';end if;
 perform 1 from public.wm_tenants where id=p_tenant for update;
 if exists(select 1 from public.wm_departments where tenant_id=p_tenant and parent_department_id=p_unit) or exists(select 1 from public.wm_members where tenant_id=p_tenant and (department_id=p_unit or p_unit=any(org_managed_unit_ids))) then raise exception '仍有下級單位、員工或主管授權，請先移除或調整';end if;
 delete from public.wm_departments where tenant_id=p_tenant and id=p_unit;
 if not found then raise exception '找不到組織單位';end if;
 return jsonb_build_object('deleted',true);
end $$;
revoke all on function public.wm_org_delete_unit(uuid,uuid) from public,anon;
grant execute on function public.wm_org_delete_unit(uuid,uuid) to authenticated;

create or replace function public.wm_org_set_member_scoped(p_member uuid,p_role text,p_reports_to uuid,p_job_title text,p_department uuid,p_units uuid[],p_review boolean)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare result jsonb;
begin
 if p_review is null or p_role is null then raise exception '角色或權限格式無效';end if;
 result:=public.wm_org_set_member(p_member,p_role,p_reports_to,p_job_title,p_department);
 update public.wm_members set org_managed_unit_ids=p_units,org_review_enabled=p_review where id=p_member;
 return result;
end $$;
revoke all on function public.wm_org_set_member_scoped(uuid,text,uuid,text,uuid,uuid[],boolean) from public,anon;
grant execute on function public.wm_org_set_member_scoped(uuid,text,uuid,text,uuid,uuid[],boolean) to authenticated;

create or replace function public.wm_org_invite_scoped(p_tenant uuid,p_email text,p_name text,p_role text,p_reports_to uuid,p_job_title text,p_branch uuid,p_department uuid,p_units uuid[],p_review boolean)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare result jsonb;
begin
 if p_review is null or p_role is null then raise exception '角色或權限格式無效';end if;
 result:=public.wm_org_invite(p_tenant,p_email,p_name,p_role,p_reports_to,p_job_title,p_branch,p_department);
 update public.wm_members set org_managed_unit_ids=p_units,org_review_enabled=p_review where id=(result->>'member_id')::uuid and tenant_id=p_tenant;
 return result;
end $$;
revoke all on function public.wm_org_invite_scoped(uuid,text,text,text,uuid,text,uuid,uuid,uuid[],boolean) from public,anon;
grant execute on function public.wm_org_invite_scoped(uuid,text,text,text,uuid,text,uuid,uuid,uuid[],boolean) to authenticated;

-- Prevent unauthorized intermediate approval steps as well as final decisions.
CREATE OR REPLACE FUNCTION public.wm_review_request_step(p_request uuid, p_approved boolean, p_note text DEFAULT ''::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE r public.wm_requests%rowtype;v_levels int;v_count int;v_actor uuid:=auth.uid();
BEGIN
 IF v_actor IS NULL THEN RAISE EXCEPTION '請先登入' USING errcode='28000';END IF;
 SELECT * INTO r FROM public.wm_requests WHERE id=p_request FOR UPDATE;
 IF NOT FOUND OR r.status<>'pending' OR NOT wm_private.can_manage(r.tenant_id) THEN
  RAISE EXCEPTION '沒有審核權限或申請已處理' USING errcode='42501';END IF;
 IF NOT wm_private.can_approve_member(r.tenant_id,r.member_id) THEN RAISE EXCEPTION '沒有審核此員工的權限' USING errcode='42501'; END IF;
 IF p_approved IS NULL OR length(coalesce(p_note,''))>500 THEN RAISE EXCEPTION '審核資料格式錯誤';END IF;
 IF r.kind<>'leave' THEN
  IF r.kind='swap' THEN RAISE EXCEPTION '換班請使用雙方確認及主管專用審核';END IF;
  PERFORM public.wm_decide_request(p_request,CASE WHEN p_approved THEN 'approved' ELSE 'rejected' END,p_note);
  RETURN jsonb_build_object('id',p_request,'status',CASE WHEN p_approved THEN 'approved' ELSE 'rejected' END);
 END IF;
 SELECT approval_levels INTO v_levels FROM public.wm_leave_policies WHERE id=r.leave_policy_id
   AND tenant_id=r.tenant_id;
 IF v_levels IS NULL THEN
  SELECT approval_levels INTO v_levels FROM public.wm_leave_policies
   WHERE tenant_id=r.tenant_id AND leave_kind=r.leave_kind
     AND effective_from<=(r.starts_at AT TIME ZONE 'Asia/Taipei')::date
   ORDER BY effective_from DESC LIMIT 1;
 END IF;
 v_levels:=coalesce(v_levels,1);
 IF NOT p_approved THEN
  PERFORM public.wm_decide_request(p_request,'rejected',p_note);
  RETURN jsonb_build_object('id',p_request,'status','rejected');
 END IF;
 IF v_levels=1 THEN
  PERFORM public.wm_decide_request(p_request,'approved',p_note);
  RETURN jsonb_build_object('id',p_request,'status','approved','steps',1);
 END IF;
 IF EXISTS(SELECT 1 FROM public.wm_members WHERE tenant_id=r.tenant_id
   AND id=r.member_id AND user_id=v_actor)
 THEN RAISE EXCEPTION '申請人不能核准自己的多層請假';END IF;
 IF EXISTS(SELECT 1 FROM public.wm_request_approval_steps WHERE request_id=p_request
   AND reviewer_id=v_actor)
 THEN RAISE EXCEPTION '多層審核必須由不同主管執行';END IF;
 SELECT count(*) INTO v_count FROM public.wm_request_approval_steps
  WHERE request_id=p_request AND tenant_id=r.tenant_id;
 IF v_count>=v_levels THEN RAISE EXCEPTION '已完成所需簽核步驟';END IF;
 INSERT INTO public.wm_request_approval_steps(tenant_id,request_id,step,reviewer_id,note)
  VALUES(r.tenant_id,p_request,v_count+1,v_actor,coalesce(p_note,''));
 INSERT INTO public.wm_request_actions(tenant_id,request_id,actor_id,action,note)
  VALUES(r.tenant_id,p_request,v_actor,'approval_stage_'||(v_count+1),p_note);
 IF v_count+1=v_levels THEN
  PERFORM public.wm_decide_request(p_request,'approved',p_note);
 END IF;
 RETURN jsonb_build_object('id',p_request,'status',CASE WHEN v_count+1=v_levels THEN 'approved' ELSE 'pending' END,
   'completed_steps',v_count+1,'required_steps',v_levels);
END $function$
;
-- Notify only actual eligible reviewers, including explicit unit managers.
create or replace function wm_private.on_workforce_request()
returns trigger language plpgsql security definer set search_path to '' as $$
declare v_member public.wm_members%rowtype;
begin
 if tg_op='INSERT' then
  for v_member in select * from public.wm_members m where m.tenant_id=new.tenant_id and m.status='active' and m.id<>new.member_id and
  (m.role in ('owner','hr') or (m.org_review_enabled and wm_private.manager_covers(new.tenant_id,m.id,new.member_id))) loop
   insert into public.wm_notifications(tenant_id,recipient_member_id,event_key,title,body)
   values(new.tenant_id,v_member.id,'request:new:'||new.id,'待審核假勤申請','新申請已送出，請前往審核中心。') on conflict do nothing;
  end loop;
 elsif tg_op='UPDATE' and new.status is distinct from old.status then
  insert into public.wm_notifications(tenant_id,recipient_member_id,event_key,title,body)
  values(new.tenant_id,new.member_id,'request:status:'||new.id||':'||new.status,'申請狀態已更新',case new.status when 'approved' then '申請已核准' when 'rejected' then '申請已駁回' when 'withdrawn' then '申請已撤回' else new.status end) on conflict do nothing;
 end if;
 return new;
end $$;
