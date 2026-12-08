-- Review-only pending availability query. A proxy need not see general employee records.
create or replace function public.wm_org_pending_availability(p_tenant uuid,p_begin timestamptz,p_end timestamptz)
returns jsonb language plpgsql stable security definer set search_path to '' as $$
declare v_self uuid;v_rows jsonb;v_total integer;
begin
 select id into v_self from public.wm_members where tenant_id=p_tenant and user_id=auth.uid() and status='active';
 if v_self is null then raise exception '沒有本企業權限' using errcode='42501';end if;
 if p_begin is null or p_end is null or p_end<=p_begin or p_end-p_begin>interval '32 days' then raise exception '待審區間無效';end if;
 with eligible as (
  select a.id,a.tenant_id,a.member_id,a.starts_at,a.ends_at,a.available,a.note,a.status,jsonb_build_object('id',m.id,'tenant_id',m.tenant_id,'status',m.status) as member
  from public.wm_availability a join public.wm_members m on m.id=a.member_id and m.tenant_id=a.tenant_id and m.status='active'
  where a.tenant_id=p_tenant and a.status='pending' and a.starts_at<p_end and a.ends_at>p_begin
  and (a.member_id=v_self or wm_private.actor_can_review(p_tenant,v_self,a.member_id,'availability',true)) order by a.starts_at,a.id limit 2001
 ) select count(*)::integer,coalesce(jsonb_agg(to_jsonb(eligible) order by starts_at,id),'[]'::jsonb) into v_total,v_rows from eligible;
 if v_total>2000 then raise exception '請縮小待審日期區間';end if;
 return v_rows;
end $$;
revoke all on function public.wm_org_pending_availability(uuid,timestamptz,timestamptz) from public,anon;
grant execute on function public.wm_org_pending_availability(uuid,timestamptz,timestamptz) to authenticated;
-- A delegated reviewer can read evidence but may never upload it on behalf of the applicant.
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
    (m.user_id=v_user OR (not p_write and wm_private.can_approve_kind(r.tenant_id,r.member_id,r.kind)))
 );
END $function$
;
create or replace function wm_private.guard_org_unit_secondary_location()
returns trigger language plpgsql security definer set search_path to '' as $$
begin
 if not new.cross_location and exists(select 1 from public.wm_members m where m.tenant_id=new.tenant_id and new.id=any(m.org_secondary_unit_ids) and m.branch_id is distinct from new.branch_id) then raise exception '仍有其他據點的兼任人員，請先調整歸屬';end if;
 return new;
end $$;
revoke all on function wm_private.guard_org_unit_secondary_location() from public,anon,authenticated;
drop trigger if exists wm_org_unit_secondary_location_guard on public.wm_departments;
create trigger wm_org_unit_secondary_location_guard before update of branch_id,cross_location on public.wm_departments for each row execute function wm_private.guard_org_unit_secondary_location();
