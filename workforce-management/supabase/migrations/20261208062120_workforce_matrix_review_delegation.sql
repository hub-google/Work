-- Organization membership, review capabilities and time-bounded delegations.
alter table public.wm_members add column if not exists org_secondary_unit_ids uuid[] not null default '{}'::uuid[];
alter table public.wm_members add column if not exists org_review_kinds text[] not null default array['leave','overtime','correction','swap','availability','leave_cancellation','leave_amendment']::text[];
create table if not exists public.wm_org_delegations(
 id uuid primary key default gen_random_uuid(), tenant_id uuid not null references public.wm_tenants(id) on delete cascade,
 principal_id uuid not null references public.wm_members(id) on delete cascade, delegate_id uuid not null references public.wm_members(id) on delete cascade,
 starts_on date not null, ends_on date not null, kinds text[] not null,
 created_by uuid not null, created_at timestamptz not null default clock_timestamp(), revoked_at timestamptz,
 check(principal_id<>delegate_id and starts_on<=ends_on)
);
alter table public.wm_org_delegations enable row level security;
revoke all on public.wm_org_delegations from anon,authenticated;
create index if not exists wm_org_delegate_lookup on public.wm_org_delegations(tenant_id,delegate_id,starts_on,ends_on) where revoked_at is null;
create or replace function wm_private.org_kinds_valid(p_kinds text[])
returns boolean language sql immutable set search_path to '' as $$
 select p_kinds is not null and not exists(select 1 from unnest(p_kinds) k where k is null or k not in ('leave','overtime','correction','swap','availability','leave_cancellation','leave_amendment'));
$$;
revoke all on function wm_private.org_kinds_valid(text[]) from public,anon,authenticated;
create or replace function wm_private.guard_org_member_extended()
returns trigger language plpgsql security definer set search_path to '' as $$
begin
 if not wm_private.org_kinds_valid(new.org_review_kinds) then raise exception '簽核權限類型無效';end if;
 if new.org_secondary_unit_ids is null or exists(select 1 from unnest(new.org_secondary_unit_ids) u where u is null or not exists(select 1 from public.wm_departments d where d.tenant_id=new.tenant_id and d.id=u and (d.cross_location or d.branch_id=new.branch_id))) then raise exception '兼任單位必須屬於同企業及可加入據點';end if;
 select coalesce(array_agg(distinct u),'{}'::uuid[]) into new.org_secondary_unit_ids from unnest(new.org_secondary_unit_ids) u where u is distinct from new.department_id;
 return new;
end $$;
revoke all on function wm_private.guard_org_member_extended() from public,anon,authenticated;
drop trigger if exists wm_org_member_extended_guard on public.wm_members;
create trigger wm_org_member_extended_guard before insert or update of department_id,branch_id,org_secondary_unit_ids,org_review_kinds,tenant_id on public.wm_members for each row execute function wm_private.guard_org_member_extended();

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
  and (m.id in(select id from legacy) or (m.role in ('employee','manager') and (m.department_id in(select id from units) or exists(select 1 from unnest(m.org_secondary_unit_ids) su where su in(select id from units)))))
 );
$function$
;
CREATE OR REPLACE FUNCTION public.wm_employee_schedule(p_tenant uuid, p_week date, p_view text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_member public.wm_members%rowtype; v_scope integer; v_target integer; v_chain uuid[]; v_depth integer; v_root uuid; v_roots uuid[]:='{}'::uuid[]; v_unit uuid; v_parent uuid; v_label text; v_rows jsonb;
begin
 if auth.uid() is null then raise exception '請先登入' using errcode='42501';end if;
 select * into v_member from public.wm_members where tenant_id=p_tenant and user_id=auth.uid() and status='active' order by id limit 1;
 if not found then raise exception '非本企業在職員工' using errcode='42501';end if;
 if p_week is null or p_week not between date '2000-01-01' and date '2150-12-31' or p_view is null or p_view not in ('mine','org') then raise exception '班表查詢參數無效';end if;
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

create or replace function wm_private.actor_can_review(p_tenant uuid,p_actor uuid,p_member uuid,p_kind text,p_delegated boolean)
returns boolean language sql stable security definer set search_path to '' as $$
 select exists(select 1 from public.wm_members a join public.wm_members t on t.tenant_id=a.tenant_id and t.id=p_member and t.status='active'
  where a.tenant_id=p_tenant and a.id=p_actor and a.status='active' and a.id<>t.id and a.role in ('owner','hr','manager')
  and (a.role in ('owner','hr') or (a.org_review_enabled and p_kind=any(a.org_review_kinds) and wm_private.manager_covers(p_tenant,a.id,t.id))
   or (p_delegated and a.role='manager' and exists(
    select 1 from public.wm_org_delegations g join public.wm_members principal on principal.id=g.principal_id and principal.tenant_id=g.tenant_id
    where g.tenant_id=p_tenant and g.delegate_id=a.id and g.revoked_at is null and (now() at time zone 'Asia/Taipei')::date between g.starts_on and g.ends_on
    and p_kind=any(g.kinds) and principal.role='manager' and principal.status='active' and principal.org_review_enabled and p_kind=any(principal.org_review_kinds)
    and wm_private.manager_covers(p_tenant,principal.id,t.id)
   ))));
$$;
revoke all on function wm_private.actor_can_review(uuid,uuid,uuid,text,boolean) from public,anon,authenticated;
create or replace function wm_private.can_approve_kind(p_tenant uuid,p_member uuid,p_kind text)
returns boolean language sql stable security definer set search_path to '' as $$
 select auth.uid() is not null and exists(select 1 from public.wm_members a where a.tenant_id=p_tenant and a.user_id=auth.uid() and wm_private.actor_can_review(p_tenant,a.id,p_member,p_kind,true));
$$;
revoke all on function wm_private.can_approve_kind(uuid,uuid,text) from public,anon;
grant execute on function wm_private.can_approve_kind(uuid,uuid,text) to authenticated;
-- Delegation is review-only; never extend member_visible or shift policies through a delegation.
drop policy if exists wm_request_delegated_read on public.wm_requests;
create policy wm_request_delegated_read on public.wm_requests for select to authenticated using(wm_private.can_approve_kind(tenant_id,member_id,kind));
drop policy if exists wm_availability_delegated_read on public.wm_availability;
create policy wm_availability_delegated_read on public.wm_availability for select to authenticated using(wm_private.can_approve_kind(tenant_id,member_id,'availability'));

CREATE OR REPLACE FUNCTION public.wm_decide_request(p_request uuid, p_decision text, p_note text DEFAULT ''::text)
 RETURNS wm_requests
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_row public.wm_requests%rowtype; v_actor uuid:=auth.uid(); v_total numeric; v_used numeric; v_need numeric; v_policy public.wm_leave_policies%rowtype; v_day date; v_balances jsonb; v_item jsonb;
begin
 if v_actor is null or p_decision not in ('approved','rejected') then raise exception '審核資料不正確'; end if;
 select * into v_row from public.wm_requests where id=p_request for update;
 if not found or not wm_private.can_manage(v_row.tenant_id) then raise exception '沒有審核權限'; end if;
 if not wm_private.can_approve_kind(v_row.tenant_id,v_row.member_id,v_row.kind) then raise exception '沒有此類申請的審核權限' using errcode='42501';end if;
 if v_row.status<>'pending' then raise exception '這筆申請已處理，不能重複審核'; end if;

 if v_row.kind='leave' and p_decision='approved' then
  select * into v_policy from public.wm_leave_policies
    where id=v_row.leave_policy_id and tenant_id=v_row.tenant_id;
  if not found then
   select * into v_policy from public.wm_leave_policies
    where tenant_id=v_row.tenant_id and leave_kind=v_row.leave_kind
    and effective_from<=(v_row.starts_at at time zone 'Asia/Taipei')::date
    order by effective_from desc limit 1;
  end if;
  if v_policy.id is not null and v_policy.balance_required then
   -- Serialize with new leave submission and entitlement modifications.
   perform 1 from public.wm_members where tenant_id=v_row.tenant_id and id=v_row.member_id for update;
   v_day:=(v_row.starts_at at time zone 'Asia/Taipei')::date;
   while (v_day::timestamp at time zone 'Asia/Taipei') < v_row.ends_at loop
    v_balances:=wm_private.leave_balance_core(v_row.tenant_id,v_row.member_id,v_day);
    select e into v_item from jsonb_array_elements(v_balances) e
     where e->>'kind'=v_row.leave_kind;
    if v_item is null then raise exception '找不到請假年度的有效額度規則';end if;
    if (v_item->>'granted_hours')::numeric+(v_item->>'carryover_hours')::numeric
     -(v_item->>'approved_hours')::numeric-(v_item->>'pending_hours')::numeric < -0.001
    then raise exception '假別可用額度不足（含待審預留時數）';end if;
    v_day:=(v_item->>'ends_before')::date;
   end loop;
  elsif v_policy.id is null then
   -- Backwards compatible for enterprises that have not configured leave policies.
   select hours into v_total from public.wm_leave_entitlements
    where tenant_id=v_row.tenant_id and member_id=v_row.member_id
    and year=extract(year from v_row.starts_at at time zone 'Asia/Taipei')::int
    and leave_kind=v_row.leave_kind for update;
   select coalesce(sum(extract(epoch from (ends_at-starts_at))/3600),0)
    into v_used from public.wm_requests
    where tenant_id=v_row.tenant_id and member_id=v_row.member_id
    and kind='leave' and leave_kind=v_row.leave_kind and status='approved'
    and extract(year from starts_at at time zone 'Asia/Taipei')=
     extract(year from v_row.starts_at at time zone 'Asia/Taipei');
   v_need:=extract(epoch from (v_row.ends_at-v_row.starts_at))/3600;
   if v_total is not null and v_used+v_need>v_total then raise exception '假別可用時數不足';end if;
  end if;
 end if;
 update public.wm_requests set status=p_decision,reviewer_id=v_actor,decided_at=clock_timestamp(),decision_note=left(coalesce(p_note,''),500) where id=p_request returning * into v_row;
 insert into public.wm_request_actions(tenant_id,request_id,actor_id,action,note) values(v_row.tenant_id,v_row.id,v_actor,p_decision,p_note);
 return v_row;
end $function$
;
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
 IF NOT wm_private.can_approve_kind(r.tenant_id,r.member_id,r.kind) THEN RAISE EXCEPTION '沒有審核此員工的權限' USING errcode='42501'; END IF;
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
CREATE OR REPLACE FUNCTION wm_private.guard_hierarchy_review()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE demo boolean;
BEGIN
 IF OLD.status IS NOT DISTINCT FROM NEW.status THEN RETURN NEW; END IF;
 SELECT is_demo INTO demo FROM public.wm_tenants WHERE id=NEW.tenant_id;
 IF COALESCE(demo,false) THEN RETURN NEW; END IF;
 IF NEW.status IN ('approved','rejected') AND NOT wm_private.can_approve_kind(NEW.tenant_id,NEW.member_id,NEW.kind) THEN
    RAISE EXCEPTION '僅能審核自己管理範圍內的員工，且不可審核自己的申請';
 END IF;
 RETURN NEW;
END $function$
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
CREATE OR REPLACE FUNCTION public.wm_decide_leave_cancellation(p_cancellation uuid, p_approve boolean, p_note text DEFAULT ''::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE c public.wm_leave_cancellations%rowtype;
 r public.wm_requests%rowtype;
 v_actor uuid:=auth.uid(); v_status text;
BEGIN
 IF v_actor IS NULL THEN RAISE EXCEPTION '請先登入' USING ERRCODE='42501'; END IF;
 IF p_approve IS NULL THEN RAISE EXCEPTION '請選擇核准或駁回'; END IF;
 SELECT * INTO c FROM public.wm_leave_cancellations
  WHERE id=p_cancellation FOR UPDATE;
 IF NOT FOUND OR c.status<>'pending'
 THEN RAISE EXCEPTION '取消申請不存在或已處理'; END IF;
 IF NOT wm_private.can_approve_kind(c.tenant_id,c.member_id,'leave_cancellation')
 THEN RAISE EXCEPTION '沒有審核此員工的權限，且不得自行核准' USING ERRCODE='42501'; END IF;
 SELECT * INTO r FROM public.wm_requests
 WHERE id=c.request_id AND tenant_id=c.tenant_id
   AND member_id=c.member_id FOR UPDATE;
 IF NOT FOUND OR r.kind<>'leave' OR r.status<>'approved'
 THEN RAISE EXCEPTION '原請假狀態已變更，請重新整理'; END IF;
 IF p_approve AND EXISTS (
  SELECT 1 FROM public.wm_period_closures cl WHERE cl.tenant_id=r.tenant_id
   AND tstzrange(r.starts_at,r.ends_at,'[)') &&
       tstzrange(make_timestamptz(cl.year,cl.month,1,0,0,0,'Asia/Taipei'),
         make_timestamptz(cl.year,cl.month,1,0,0,0,'Asia/Taipei')+interval '1 month','[)')
 ) THEN RAISE EXCEPTION '原假期已月結，須使用追溯更正流程'; END IF;
 v_status:=CASE WHEN p_approve THEN 'approved' ELSE 'rejected' END;
 UPDATE public.wm_leave_cancellations
  SET status=v_status,decided_by=v_actor,decided_at=clock_timestamp(),
      decision_note=left(coalesce(p_note,''),500)
  WHERE id=c.id;
 IF p_approve THEN
  UPDATE public.wm_requests
    SET status='cancelled',reviewer_id=v_actor,decided_at=clock_timestamp(),
      decision_note='原核准假期已經審核取消'
    WHERE id=r.id AND status='approved';
 END IF;
 INSERT INTO public.wm_request_actions(tenant_id,request_id,actor_id,action,note)
  VALUES(r.tenant_id,r.id,v_actor,
    CASE WHEN p_approve THEN 'leave_cancel_approved' ELSE 'leave_cancel_rejected' END,
    left(coalesce(p_note,''),500));
 INSERT INTO public.wm_audit(tenant_id,actor_id,action,target_type,target_id,details)
 VALUES(r.tenant_id,v_actor,'leave_cancellation_decided','request',r.id,
   jsonb_build_object('cancellation_id',c.id,'decision',v_status));
 INSERT INTO public.wm_notifications(tenant_id,recipient_member_id,event_key,title,body)
 VALUES(r.tenant_id,r.member_id,'leave_cancel:'||c.id||':'||v_status,
  '請假取消申請結果',CASE WHEN p_approve THEN '主管已核准取消原請假，假期額度將依規則重新計算。'
                       ELSE '主管已駁回取消申請，原核准假期仍有效。' END)
 ON CONFLICT DO NOTHING;
 RETURN jsonb_build_object('id',c.id,'request_id',r.id,
  'status',v_status,'original_status',CASE WHEN p_approve THEN 'cancelled' ELSE 'approved' END);
END $function$
;
CREATE OR REPLACE FUNCTION public.wm_review_leave_amendment(p_amendment uuid, p_approved boolean, p_note text DEFAULT ''::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE a public.wm_leave_amendments%rowtype;r public.wm_requests%rowtype;
 v_actor uuid:=auth.uid();v_steps integer;v_required integer;v_policy public.wm_leave_policies%rowtype;
 v_day date;v_until date;v_value jsonb;v_item jsonb;v_begin timestamptz;v_end timestamptz;
 v_year int;v_limit numeric;v_used numeric;v_legacy_grant numeric;
 v_policy_id uuid;
BEGIN
 IF v_actor IS NULL THEN RAISE EXCEPTION '請先登入' USING ERRCODE='42501'; END IF;
 IF p_approved IS NULL OR length(coalesce(p_note,''))>500
 THEN RAISE EXCEPTION '審核資料格式錯誤'; END IF;
 SELECT * INTO a FROM public.wm_leave_amendments WHERE id=p_amendment FOR UPDATE;
 IF NOT FOUND OR a.status<>'pending' THEN RAISE EXCEPTION '這筆日期變更已處理或不存在'; END IF;
 IF NOT wm_private.can_approve_kind(a.tenant_id,a.member_id,'leave_amendment')
 THEN RAISE EXCEPTION '不能審核自己的假單或非管理範圍員工' USING ERRCODE='42501'; END IF;
 SELECT * INTO r FROM public.wm_requests
 WHERE id=a.request_id AND tenant_id=a.tenant_id AND member_id=a.member_id FOR UPDATE;
 IF NOT FOUND OR r.kind<>'leave' OR r.status<>'approved'
   OR r.starts_at<>a.original_starts_at OR r.ends_at<>a.original_ends_at
 THEN RAISE EXCEPTION '原假單已變更，不能套用過期的申請'; END IF;
 IF EXISTS(SELECT 1 FROM public.wm_leave_cancellations c
  WHERE c.request_id=r.id AND c.status='pending')
 THEN RAISE EXCEPTION '已有待審請假取消申請，請先處理'; END IF;
 IF a.proposed_starts_at<=clock_timestamp() OR r.starts_at<=clock_timestamp()
 THEN RAISE EXCEPTION '請假已開始，不可使用一般日期變更流程'; END IF;
 IF EXISTS(SELECT 1 FROM public.wm_period_closures c WHERE c.tenant_id=r.tenant_id
  AND (tstzrange(r.starts_at,r.ends_at,'[)') &&
    tstzrange(make_timestamptz(c.year,c.month,1,0,0,0,'Asia/Taipei'),
     make_timestamptz(c.year,c.month,1,0,0,0,'Asia/Taipei')+interval '1 month','[)')
  OR tstzrange(a.proposed_starts_at,a.proposed_ends_at,'[)') &&
    tstzrange(make_timestamptz(c.year,c.month,1,0,0,0,'Asia/Taipei'),
     make_timestamptz(c.year,c.month,1,0,0,0,'Asia/Taipei')+interval '1 month','[)')))
 THEN RAISE EXCEPTION '有月份已月結，無法直接變更';END IF;
 IF NOT p_approved THEN
   UPDATE public.wm_leave_amendments
     SET status='rejected',decided_by=v_actor,decided_at=clock_timestamp(),
        decision_note=left(coalesce(p_note,''),500) WHERE id=a.id;
 ELSE
   IF EXISTS(SELECT 1 FROM public.wm_leave_amendment_steps
    WHERE amendment_id=a.id AND reviewer_id=v_actor)
   THEN RAISE EXCEPTION '多層簽核須由不同主管核准'; END IF;
   SELECT * INTO v_policy FROM public.wm_leave_policies
    WHERE tenant_id=r.tenant_id AND leave_kind=r.leave_kind
      AND effective_from<=(a.proposed_starts_at AT TIME ZONE 'Asia/Taipei')::date
    ORDER BY effective_from DESC LIMIT 1;
   IF FOUND AND NOT v_policy.is_active THEN
      RAISE EXCEPTION '新期間適用的假別政策已停用'; END IF;
   v_required:=greatest(a.required_steps,coalesce(v_policy.approval_levels,1));
   IF v_required>3 THEN RAISE EXCEPTION '新的假別政策需要更多簽核層數，請由人資調整流程'; END IF;
   SELECT count(*) INTO v_steps FROM public.wm_leave_amendment_steps
    WHERE amendment_id=a.id AND tenant_id=a.tenant_id;
   INSERT INTO public.wm_leave_amendment_steps(tenant_id,amendment_id,step,reviewer_id,note)
     VALUES(a.tenant_id,a.id,v_steps+1,v_actor,left(coalesce(p_note,''),500));
   IF v_steps+1<v_required THEN
     INSERT INTO public.wm_request_actions(tenant_id,request_id,actor_id,action,note)
     VALUES(r.tenant_id,r.id,v_actor,'leave_amendment_stage_'||(v_steps+1),left(p_note,500));
     RETURN jsonb_build_object('id',a.id,'status','pending',
       'completed_steps',v_steps+1,'required_steps',v_required);
   END IF;
   -- Serialize with all concurrent requests/entitlement changes for this member.
   PERFORM 1 FROM public.wm_members WHERE id=r.member_id AND tenant_id=r.tenant_id FOR UPDATE;
   IF EXISTS(SELECT 1 FROM public.wm_requests other
     WHERE other.tenant_id=r.tenant_id AND other.member_id=r.member_id
       AND other.id<>r.id AND other.kind='leave'
       AND other.status IN('pending','approved')
       AND tstzrange(other.starts_at,other.ends_at,'[)') &&
          tstzrange(a.proposed_starts_at,a.proposed_ends_at,'[)'))
   THEN RAISE EXCEPTION '新期間與其他待審或已核准請假重疊'; END IF;
   IF v_policy.id IS NOT NULL AND v_policy.requires_document AND NOT EXISTS(
     SELECT 1 FROM public.wm_request_documents d
      JOIN storage.objects o ON o.bucket_id='wm-private-evidence' AND o.name=d.storage_path
      WHERE d.request_id=r.id AND d.tenant_id=r.tenant_id)
   THEN RAISE EXCEPTION '此假別必須先提供有效證明附件'; END IF;
   v_policy_id:=coalesce(v_policy.id,r.leave_policy_id);
   UPDATE public.wm_requests
   SET starts_at=a.proposed_starts_at,ends_at=a.proposed_ends_at,
       leave_policy_id=v_policy_id
   WHERE id=r.id;
   -- Validate recalculated period balances AFTER the atomic update; any
   -- failure aborts the entire transaction and restores the previous dates.
   v_day:=(a.proposed_starts_at AT TIME ZONE 'Asia/Taipei')::date;
   WHILE (v_day::timestamp AT TIME ZONE 'Asia/Taipei')<a.proposed_ends_at LOOP
     v_value:=wm_private.leave_balance_core(r.tenant_id,r.member_id,v_day);
     SELECT e INTO v_item FROM jsonb_array_elements(v_value) e
       WHERE e->>'kind'=r.leave_kind;
     IF v_item IS NOT NULL THEN
       IF coalesce((v_item->>'balance_required')::boolean,false) AND
         (v_item->>'granted_hours')::numeric+
         (v_item->>'carryover_hours')::numeric-
         (v_item->>'approved_hours')::numeric-
         (v_item->>'pending_hours')::numeric < -0.001
       THEN RAISE EXCEPTION '變更後的假期額度不足（包含待審時數）';END IF;
       v_until:=(v_item->>'ends_before')::date;
     ELSE
       -- Legacy tenants without leave policy: enforce configured grants.
       v_year:=extract(year FROM v_day)::int;
       v_until:=make_date(v_year+1,1,1);
       SELECT sum(hours) INTO v_legacy_grant FROM public.wm_leave_entitlements
         WHERE tenant_id=r.tenant_id AND member_id=r.member_id
          AND year=v_year AND leave_kind=r.leave_kind;
       IF v_legacy_grant IS NOT NULL THEN
         v_begin:=make_date(v_year,1,1)::timestamp AT TIME ZONE 'Asia/Taipei';
         v_end:=v_until::timestamp AT TIME ZONE 'Asia/Taipei';
         SELECT coalesce(sum(extract(epoch FROM least(q.ends_at,v_end)-greatest(q.starts_at,v_begin))/3600),0)
         INTO v_used FROM public.wm_requests q
         WHERE q.tenant_id=r.tenant_id AND q.member_id=r.member_id
           AND q.kind='leave' AND q.leave_kind=r.leave_kind
           AND q.status IN('pending','approved') AND q.starts_at<v_end AND q.ends_at>v_begin;
         IF v_used>v_legacy_grant+0.001 THEN RAISE EXCEPTION '假期額度不足'; END IF;
       END IF;
     END IF;
     IF v_until<=v_day THEN RAISE EXCEPTION '年度假別政策期間錯誤'; END IF;
     v_day:=v_until;
   END LOOP;
   UPDATE public.wm_leave_amendments
    SET status='approved',decided_by=v_actor,decided_at=clock_timestamp(),
        decision_note=left(coalesce(p_note,''),500)
    WHERE id=a.id;
 END IF;
 INSERT INTO public.wm_request_actions(tenant_id,request_id,actor_id,action,note)
 VALUES(r.tenant_id,r.id,v_actor,
  CASE WHEN p_approved THEN 'leave_amendment_approved' ELSE 'leave_amendment_rejected' END,
  left(coalesce(p_note,''),500));
 INSERT INTO public.wm_audit(tenant_id,actor_id,action,target_type,target_id,details)
 VALUES(r.tenant_id,v_actor,'leave_amendment_decided','request',r.id,
  jsonb_build_object('amendment_id',a.id,'decision',
  CASE WHEN p_approved THEN 'approved' ELSE 'rejected' END,
  'before',jsonb_build_object('starts_at',a.original_starts_at,'ends_at',a.original_ends_at,'policy_id',r.leave_policy_id),
  'after',jsonb_build_object('starts_at',a.proposed_starts_at,'ends_at',a.proposed_ends_at,'policy_id',v_policy_id)));
 INSERT INTO public.wm_notifications(tenant_id,recipient_member_id,event_key,title,body)
 VALUES(r.tenant_id,r.member_id,'leave_amend:'||a.id||':'||
    CASE WHEN p_approved THEN 'approved' ELSE 'rejected' END,
   '請假日期變更審核結果',
   CASE WHEN p_approved THEN '主管已核准修改請假日期。'
    ELSE '主管已駁回請假日期變更，原核准日期維持不變。' END)
 ON CONFLICT DO NOTHING;
 RETURN jsonb_build_object('id',a.id,'request_id',r.id,
   'status',CASE WHEN p_approved THEN 'approved' ELSE 'rejected' END,
   'completed_steps',CASE WHEN p_approved THEN v_required ELSE 0 END,
   'required_steps',a.required_steps);
END $function$
;
CREATE OR REPLACE FUNCTION public.wm_review_availability(p_availability uuid, p_approved boolean, p_note text DEFAULT ''::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v public.wm_availability%rowtype;v_status text;v_actor uuid:=auth.uid();
BEGIN
 IF v_actor IS NULL THEN RAISE EXCEPTION '請先登入' USING ERRCODE='42501'; END IF;
 IF p_approved IS NULL THEN RAISE EXCEPTION '請選擇核准或駁回'; END IF;
 SELECT * INTO v FROM public.wm_availability WHERE id=p_availability FOR UPDATE;
 IF NOT FOUND OR v.status<>'pending' THEN RAISE EXCEPTION '可排班時段不存在或已處理'; END IF;
 IF NOT wm_private.can_approve_kind(v.tenant_id,v.member_id,'availability')
 THEN RAISE EXCEPTION '只能審核授權團隊成員，且不得自行核准' USING ERRCODE='42501'; END IF;
 v_status:=CASE WHEN p_approved THEN 'approved' ELSE 'rejected' END;
 UPDATE public.wm_availability SET status=v_status,
  reviewed_at=clock_timestamp(),reviewed_by=v_actor,
  review_note=left(coalesce(p_note,''),500) WHERE id=v.id;
 INSERT INTO public.wm_audit(tenant_id,actor_id,action,target_type,target_id,details)
 VALUES(v.tenant_id,v_actor,'availability_reviewed','availability',v.id,
  jsonb_build_object('status',v_status,'note',left(coalesce(p_note,''),500)));
 INSERT INTO public.wm_notifications(tenant_id,recipient_member_id,event_key,title,body)
 VALUES(v.tenant_id,v.member_id,'availability:'||v.id||':'||v_status,
  '排班時段審核結果',CASE WHEN p_approved THEN '你提交的可排班時段已核准。'
  ELSE '你提交的可排班時段已被駁回，請查看審核意見。' END)
 ON CONFLICT DO NOTHING;
 RETURN jsonb_build_object('id',v.id,'status',v_status);
END $function$
;
CREATE OR REPLACE FUNCTION public.wm_list_leave_cancellations(p_tenant uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_actor uuid:=auth.uid();v_result jsonb;
BEGIN
 IF v_actor IS NULL OR wm_private.my_role(p_tenant) IS NULL
 THEN RAISE EXCEPTION '無法查看此企業假勤取消紀錄' USING ERRCODE='42501'; END IF;
 SELECT coalesce(jsonb_agg(to_jsonb(row) ORDER BY row.requested_at DESC),'[]'::jsonb)
 INTO v_result
 FROM (
  SELECT c.id,c.request_id,c.member_id,c.status,c.reason,
   c.requested_at,c.decided_at,c.decision_note,r.starts_at,r.ends_at,r.leave_kind
  FROM public.wm_leave_cancellations c
   JOIN public.wm_requests r ON r.id=c.request_id AND r.tenant_id=c.tenant_id
  WHERE c.tenant_id=p_tenant
   AND (wm_private.member_visible(p_tenant,c.member_id) or wm_private.can_approve_kind(p_tenant,c.member_id,'leave_cancellation'))
  ORDER BY c.requested_at DESC LIMIT 100
 ) row;
 RETURN v_result;
END $function$
;
CREATE OR REPLACE FUNCTION public.wm_list_leave_amendments(p_tenant uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
 IF auth.uid() IS NULL OR wm_private.my_role(p_tenant) IS NULL
 THEN RAISE EXCEPTION '沒有查看此企業資料的權限' USING ERRCODE='42501'; END IF;
 RETURN COALESCE((
 SELECT jsonb_agg(to_jsonb(a) ||
  jsonb_build_object('completed_steps',(
   SELECT count(*) FROM public.wm_leave_amendment_steps s WHERE s.amendment_id=a.id)
  ) ORDER BY a.requested_at DESC)
 FROM (
   SELECT am.id,am.request_id,am.member_id,am.original_starts_at,am.original_ends_at,
    am.proposed_starts_at,am.proposed_ends_at,am.reason,am.status,am.requested_at,
    am.decided_at,am.decision_note,am.required_steps
   FROM public.wm_leave_amendments am
   WHERE am.tenant_id=p_tenant AND (wm_private.member_visible(p_tenant,am.member_id) or wm_private.can_approve_kind(p_tenant,am.member_id,'leave_amendment'))
   ORDER BY am.requested_at DESC LIMIT 200
 ) a),'[]'::jsonb);
END $function$
;
CREATE OR REPLACE FUNCTION public.wm_request_step_status(p_tenant uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
 IF auth.uid() IS NULL OR wm_private.my_role(p_tenant) IS NULL THEN
  RAISE EXCEPTION '沒有查看本企業簽核權限' USING errcode='42501';END IF;
 RETURN coalesce((SELECT jsonb_agg(jsonb_build_object(
    'request_id',s.request_id,'step',s.step,'reviewer_id',s.reviewer_id,
    'reviewed_at',s.reviewed_at) ORDER BY s.reviewed_at)
    FROM public.wm_request_approval_steps s JOIN public.wm_requests r
      ON r.id=s.request_id AND r.tenant_id=s.tenant_id
    WHERE s.tenant_id=p_tenant AND (wm_private.member_visible(r.tenant_id,r.member_id) or wm_private.can_approve_kind(r.tenant_id,r.member_id,r.kind))
    ),'[]'::jsonb);
END $function$
;
CREATE OR REPLACE FUNCTION wm_private.can_access_evidence(p_path text, p_write boolean)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_tenant uuid;v_request uuid;v_file text;v_user uuid:=auth.uid();
BEGIN
 IF v_user IS NULL OR p_path IS NULL OR p_write IS NULL THEN RETURN false;END IF;
 IF p_path !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.(pdf|jpg|jpeg|png)$'
 THEN RETURN false;END IF;
 v_tenant:=split_part(p_path,'/',1)::uuid;
 v_request:=split_part(p_path,'/',2)::uuid;
 RETURN EXISTS(
  SELECT 1 FROM public.wm_requests r
   JOIN public.wm_members m ON m.id=r.member_id AND m.tenant_id=r.tenant_id
  WHERE r.id=v_request AND r.tenant_id=v_tenant AND
    (not p_write OR r.status='pending') AND
    (m.user_id=v_user OR wm_private.can_approve_kind(r.tenant_id,r.member_id,r.kind))
 );
END $function$
;
CREATE OR REPLACE FUNCTION wm_private.on_workforce_request()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_member public.wm_members%rowtype;
begin
 if tg_op='INSERT' then
  for v_member in select * from public.wm_members m where m.tenant_id=new.tenant_id and m.status='active' and m.id<>new.member_id and
  wm_private.actor_can_review(new.tenant_id,m.id,new.member_id,new.kind,true) loop
   insert into public.wm_notifications(tenant_id,recipient_member_id,event_key,title,body)
   values(new.tenant_id,v_member.id,'request:new:'||new.id,'待審核假勤申請','新申請已送出，請前往審核中心。') on conflict do nothing;
  end loop;
 elsif tg_op='UPDATE' and new.status is distinct from old.status then
  insert into public.wm_notifications(tenant_id,recipient_member_id,event_key,title,body)
  values(new.tenant_id,new.member_id,'request:status:'||new.id||':'||new.status,'申請狀態已更新',case new.status when 'approved' then '申請已核准' when 'rejected' then '申請已駁回' when 'withdrawn' then '申請已撤回' else new.status end) on conflict do nothing;
 end if;
 return new;
end $function$
;

create or replace function public.wm_org_review_access(p_tenant uuid)
returns jsonb language plpgsql stable security definer set search_path to '' as $$
declare a public.wm_members%rowtype;
begin
 select * into a from public.wm_members where tenant_id=p_tenant and user_id=auth.uid() and status='active';
 if not found then raise exception '沒有本企業權限' using errcode='42501';end if;
 if a.role<>'manager' then return '[]'::jsonb;end if;
 return coalesce((select jsonb_agg(jsonb_build_object('member_id',m.id,'name',m.display_name,'kinds',k.kinds))
 from public.wm_members m cross join lateral(select array_agg(kind) as kinds from unnest(array['leave','overtime','correction','swap','availability','leave_cancellation','leave_amendment']) kind where wm_private.actor_can_review(p_tenant,a.id,m.id,kind,true)) k
 where m.tenant_id=p_tenant and m.status='active' and cardinality(k.kinds)>0),'[]'::jsonb);
end $$;
revoke all on function public.wm_org_review_access(uuid) from public,anon;
grant execute on function public.wm_org_review_access(uuid) to authenticated;

create or replace function public.wm_org_save_delegation(p_tenant uuid,p_principal uuid,p_delegate uuid,p_start date,p_end date,p_kinds text[])
returns jsonb language plpgsql security definer set search_path to '' as $$
declare v_id uuid;
begin
 if auth.uid() is null or coalesce(wm_private.my_role(p_tenant) not in ('owner','hr'),true) then raise exception '沒有代理設定權限' using errcode='42501';end if;
 if p_principal=p_delegate or p_start is null or p_end is null or p_start>p_end or p_end<(now() at time zone 'Asia/Taipei')::date or not wm_private.org_kinds_valid(p_kinds) or cardinality(p_kinds)=0 then raise exception '代理期間或類型無效';end if;
 if (select count(*) from public.wm_members where tenant_id=p_tenant and id in(p_principal,p_delegate) and role='manager' and status='active' and user_id is not null)<>2 then raise exception '代理雙方必須是本企業已登入綁定的在職主管';end if;
 insert into public.wm_org_delegations(tenant_id,principal_id,delegate_id,starts_on,ends_on,kinds,created_by) values(p_tenant,p_principal,p_delegate,p_start,p_end,p_kinds,auth.uid()) returning id into v_id;
 return jsonb_build_object('id',v_id);
end $$;
create or replace function public.wm_org_revoke_delegation(p_tenant uuid,p_id uuid)
returns jsonb language plpgsql security definer set search_path to '' as $$
begin
 if auth.uid() is null or coalesce(wm_private.my_role(p_tenant) not in ('owner','hr'),true) then raise exception '沒有代理設定權限' using errcode='42501';end if;
 update public.wm_org_delegations set revoked_at=clock_timestamp() where tenant_id=p_tenant and id=p_id and revoked_at is null;
 if not found then raise exception '代理紀錄不存在或已撤銷';end if;
 return jsonb_build_object('revoked',true);
end $$;
create or replace function public.wm_org_list_delegations(p_tenant uuid)
returns jsonb language plpgsql stable security definer set search_path to '' as $$
begin
 if auth.uid() is null or coalesce(wm_private.my_role(p_tenant) not in ('owner','hr'),true) then raise exception '沒有代理設定權限' using errcode='42501';end if;
 return coalesce((select jsonb_agg(to_jsonb(g) order by created_at desc) from public.wm_org_delegations g where tenant_id=p_tenant),'[]'::jsonb);
end $$;
revoke all on function public.wm_org_save_delegation(uuid,uuid,uuid,date,date,text[]),public.wm_org_revoke_delegation(uuid,uuid),public.wm_org_list_delegations(uuid) from public,anon;
grant execute on function public.wm_org_save_delegation(uuid,uuid,uuid,date,date,text[]),public.wm_org_revoke_delegation(uuid,uuid),public.wm_org_list_delegations(uuid) to authenticated;

-- Atomic update of current organization membership and individual review capabilities.
create or replace function public.wm_org_set_member_extended(p_member uuid,p_role text,p_reports_to uuid,p_job_title text,p_department uuid,p_units uuid[],p_review boolean,p_secondary uuid[],p_kinds text[])
returns jsonb language plpgsql security definer set search_path to '' as $$
declare result jsonb;
begin
 if not wm_private.org_kinds_valid(p_kinds) or p_secondary is null then raise exception '組織或簽核權限格式無效';end if;
 result:=public.wm_org_set_member_scoped(p_member,p_role,p_reports_to,p_job_title,p_department,p_units,p_review);
 update public.wm_members set org_secondary_unit_ids=p_secondary,org_review_kinds=p_kinds where id=p_member;
 return result;
end $$;
create or replace function public.wm_org_invite_extended(p_tenant uuid,p_email text,p_name text,p_role text,p_reports_to uuid,p_job_title text,p_branch uuid,p_department uuid,p_units uuid[],p_review boolean,p_secondary uuid[],p_kinds text[])
returns jsonb language plpgsql security definer set search_path to '' as $$
declare result jsonb;
begin
 if not wm_private.org_kinds_valid(p_kinds) or p_secondary is null then raise exception '組織或簽核權限格式無效';end if;
 result:=public.wm_org_invite_scoped(p_tenant,p_email,p_name,p_role,p_reports_to,p_job_title,p_branch,p_department,p_units,p_review);
 update public.wm_members set org_secondary_unit_ids=p_secondary,org_review_kinds=p_kinds where tenant_id=p_tenant and id=(result->>'member_id')::uuid;
 return result;
end $$;
revoke all on function public.wm_org_set_member_extended(uuid,text,uuid,text,uuid,uuid[],boolean,uuid[],text[]),public.wm_org_invite_extended(uuid,text,text,text,uuid,text,uuid,uuid,uuid[],boolean,uuid[],text[]) from public,anon;
grant execute on function public.wm_org_set_member_extended(uuid,text,uuid,text,uuid,uuid[],boolean,uuid[],text[]),public.wm_org_invite_extended(uuid,text,text,text,uuid,text,uuid,uuid,uuid[],boolean,uuid[],text[]) to authenticated;
-- Do not allow deletion of a unit with secondary memberships.
create or replace function wm_private.guard_org_unit_secondary()
returns trigger language plpgsql security definer set search_path to '' as $$
begin
 if exists(select 1 from public.wm_members where tenant_id=old.tenant_id and old.id=any(org_secondary_unit_ids)) then raise exception '仍有兼任組織人員，請先調整歸屬';end if;
 return old;
end $$;
revoke all on function wm_private.guard_org_unit_secondary() from public,anon,authenticated;
drop trigger if exists wm_org_unit_secondary_guard on public.wm_departments;
create trigger wm_org_unit_secondary_guard before delete on public.wm_departments for each row execute function wm_private.guard_org_unit_secondary();
