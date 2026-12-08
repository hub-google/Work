-- Minimal append-only organization history (no payroll, credentials, or request content).
create table if not exists public.wm_org_versions(
 id bigint generated always as identity primary key, tenant_id uuid not null references public.wm_tenants(id) on delete cascade,
 entity text not null check(entity in ('unit','member','levels')), entity_id uuid not null,
 changed_at timestamptz not null default clock_timestamp(), actor_id uuid, data jsonb
);
alter table public.wm_org_versions enable row level security;
revoke all on public.wm_org_versions from anon,authenticated;
create index if not exists wm_org_versions_lookup on public.wm_org_versions(tenant_id,entity,entity_id,changed_at desc,id desc);
create or replace function wm_private.org_record(p_entity text,p_row jsonb)
returns jsonb language sql immutable set search_path to '' as $$
 select case p_entity
 when 'unit' then jsonb_build_object('id',p_row->'id','name',p_row->'name','branch_id',p_row->'branch_id','parent_department_id',p_row->'parent_department_id','cross_location',coalesce(p_row->'cross_location','false'::jsonb))
 when 'member' then jsonb_build_object('id',p_row->'id','display_name',p_row->'display_name','employee_code',p_row->'employee_code','branch_id',p_row->'branch_id','role',p_row->'role','status',p_row->'status','job_title',p_row->'job_title','reports_to',p_row->'reports_to','department_id',p_row->'department_id','org_secondary_unit_ids',p_row->'org_secondary_unit_ids','org_managed_unit_ids',p_row->'org_managed_unit_ids','org_review_enabled',p_row->'org_review_enabled','org_review_kinds',p_row->'org_review_kinds')
 else jsonb_build_object('org_level_names',p_row->'org_level_names','org_schedule_level',p_row->'org_schedule_level','org_schedule_scope',p_row->'org_schedule_scope') end;
$$;
revoke all on function wm_private.org_record(text,jsonb) from public,anon,authenticated;
create or replace function wm_private.record_org_version()
returns trigger language plpgsql security definer set search_path to '' as $$
declare v_entity text:=tg_argv[0];v_new jsonb;v_old jsonb;v_row jsonb;v_tenant uuid;v_id uuid;
begin
 if tg_op<>'DELETE' then v_new:=wm_private.org_record(v_entity,to_jsonb(new));end if;
 if tg_op<>'INSERT' then v_old:=wm_private.org_record(v_entity,to_jsonb(old));end if;
 if v_new is not distinct from v_old then return coalesce(new,old);end if;
 v_row:=case when tg_op='DELETE' then to_jsonb(old) else to_jsonb(new) end;
 v_tenant:=(v_row->>'tenant_id')::uuid;v_id:=case when v_entity='levels' then v_tenant else (v_row->>'id')::uuid end;
 if exists(select 1 from public.wm_tenants where id=v_tenant) then
  insert into public.wm_org_versions(tenant_id,entity,entity_id,actor_id,data) values(v_tenant,v_entity,v_id,auth.uid(),v_new);
 end if;
 return coalesce(new,old);
end $$;
revoke all on function wm_private.record_org_version() from public,anon,authenticated;
drop trigger if exists wm_org_unit_history on public.wm_departments;
create trigger wm_org_unit_history after insert or update or delete on public.wm_departments for each row execute function wm_private.record_org_version('unit');
drop trigger if exists wm_org_member_history on public.wm_members;
create trigger wm_org_member_history after insert or update or delete on public.wm_members for each row execute function wm_private.record_org_version('member');
drop trigger if exists wm_org_level_history on public.wm_attendance_rules;
create trigger wm_org_level_history after insert or update or delete on public.wm_attendance_rules for each row execute function wm_private.record_org_version('levels');
insert into public.wm_org_versions(tenant_id,entity,entity_id,data)
select d.tenant_id,'unit',d.id,wm_private.org_record('unit',to_jsonb(d)) from public.wm_departments d
where not exists(select 1 from public.wm_org_versions v where v.tenant_id=d.tenant_id and v.entity='unit' and v.entity_id=d.id);
insert into public.wm_org_versions(tenant_id,entity,entity_id,data)
select m.tenant_id,'member',m.id,wm_private.org_record('member',to_jsonb(m)) from public.wm_members m
where not exists(select 1 from public.wm_org_versions v where v.tenant_id=m.tenant_id and v.entity='member' and v.entity_id=m.id);
insert into public.wm_org_versions(tenant_id,entity,entity_id,data)
select r.tenant_id,'levels',r.tenant_id,wm_private.org_record('levels',to_jsonb(r)) from public.wm_attendance_rules r
where not exists(select 1 from public.wm_org_versions v where v.tenant_id=r.tenant_id and v.entity='levels' and v.entity_id=r.tenant_id);
create or replace function public.wm_org_snapshot(p_tenant uuid,p_at timestamptz default null)
returns jsonb language plpgsql stable security definer set search_path to '' as $$
declare v_units jsonb;v_members jsonb;v_levels jsonb;v_first timestamptz;
begin
 if auth.uid() is null or coalesce(wm_private.my_role(p_tenant) not in ('owner','hr'),true) then raise exception '沒有組織歷史查看權限' using errcode='42501';end if;
 select min(changed_at) into v_first from public.wm_org_versions where tenant_id=p_tenant;
 if p_at is null then
  select coalesce(jsonb_agg(wm_private.org_record('unit',to_jsonb(d)) order by d.name,d.id),'[]'::jsonb) into v_units from public.wm_departments d where tenant_id=p_tenant;
  select coalesce(jsonb_agg(wm_private.org_record('member',to_jsonb(m)) order by m.employee_code,m.id),'[]'::jsonb) into v_members from public.wm_members m where tenant_id=p_tenant;
  select wm_private.org_record('levels',to_jsonb(r)) into v_levels from public.wm_attendance_rules r where tenant_id=p_tenant;
 else
  if p_at>clock_timestamp() then raise exception '不能查詢未來的歷史版本';end if;
  if v_first is null or p_at<v_first then raise exception '此時間早於可查詢的組織歷史起點';end if;
  with latest as (select distinct on(entity,entity_id) entity,entity_id,data from public.wm_org_versions where tenant_id=p_tenant and changed_at<=p_at order by entity,entity_id,changed_at desc,id desc)
  select coalesce(jsonb_agg(data order by data->>'name',entity_id) filter(where entity='unit' and data is not null),'[]'::jsonb),
  coalesce(jsonb_agg(data order by data->>'employee_code',entity_id) filter(where entity='member' and data is not null),'[]'::jsonb),
  (jsonb_agg(data) filter(where entity='levels' and data is not null))->0 into v_units,v_members,v_levels from latest;
 end if;
 return jsonb_build_object('format','work-org-v1','tenant_id',p_tenant,'as_of',coalesce(p_at,clock_timestamp()),'history_start',v_first,'units',v_units,'members',v_members,'levels',v_levels);
end $$;
revoke all on function public.wm_org_snapshot(uuid,timestamptz) from public,anon;
grant execute on function public.wm_org_snapshot(uuid,timestamptz) to authenticated;

-- Merge-only import: existing members only; no mass deletion or account invitation.
create or replace function wm_private.org_import_merge(p_tenant uuid,p_payload jsonb)
returns jsonb language plpgsql security definer set search_path to '' as $$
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
  perform public.wm_org_set_member_extended(v_old.id,
   coalesce(m->>'role',v_old.role),
   case when m?'reports_to' then nullif(m->>'reports_to','')::uuid else v_old.reports_to end,
   coalesce(m->>'job_title',v_old.job_title,''),
   case when m?'department_id' then nullif(m->>'department_id','')::uuid else v_old.department_id end,
   case when jsonb_typeof(m->'org_managed_unit_ids')='array' then array(select x::uuid from jsonb_array_elements_text(m->'org_managed_unit_ids') x) when m?'org_managed_unit_ids' then null else v_old.org_managed_unit_ids end,
   coalesce((m->>'org_review_enabled')::boolean,v_old.org_review_enabled),
   case when jsonb_typeof(m->'org_secondary_unit_ids')='array' then array(select x::uuid from jsonb_array_elements_text(m->'org_secondary_unit_ids') x) else v_old.org_secondary_unit_ids end,
   case when jsonb_typeof(m->'org_review_kinds')='array' then array(select x from jsonb_array_elements_text(m->'org_review_kinds') x) else v_old.org_review_kinds end);
  v_count:=v_count+1;
 end loop;
 return jsonb_build_object('units',v_n,'members',v_count);
end $$;
revoke all on function wm_private.org_import_merge(uuid,jsonb) from public,anon,authenticated;
create or replace function public.wm_org_import(p_tenant uuid,p_payload jsonb,p_preview boolean)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare v_result jsonb;
begin
 if p_preview is null then raise exception '請指定預覽或正式匯入';end if;
 if p_preview then
  begin
   v_result:=wm_private.org_import_merge(p_tenant,p_payload);
   raise exception using errcode='PZ001',message='preview rollback';
  exception when sqlstate 'PZ001' then return v_result||jsonb_build_object('preview',true);end;
 end if;
 return wm_private.org_import_merge(p_tenant,p_payload)||jsonb_build_object('preview',false);
end $$;
revoke all on function public.wm_org_import(uuid,jsonb,boolean) from public,anon;
grant execute on function public.wm_org_import(uuid,jsonb,boolean) to authenticated;

-- Effective dates: one atomic plan, rechecked against original administrator authority at execution.
create table if not exists public.wm_org_change_plans(
 id uuid primary key default gen_random_uuid(),tenant_id uuid not null references public.wm_tenants(id) on delete cascade,
 effective_on date not null,payload jsonb not null,created_by uuid not null,created_at timestamptz not null default clock_timestamp(),
 status text not null default 'pending' check(status in ('pending','applied','failed','cancelled')),processed_at timestamptz,error text
);
alter table public.wm_org_change_plans enable row level security;
revoke all on public.wm_org_change_plans from anon,authenticated;
create index if not exists wm_org_plan_due on public.wm_org_change_plans(effective_on,created_at) where status='pending';
create or replace function public.wm_org_plan_change(p_tenant uuid,p_effective date,p_payload jsonb)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare v_id uuid;v_result jsonb;
begin
 if p_effective is null or p_effective<=(now() at time zone 'Asia/Taipei')::date then raise exception '預定生效日必須在今天之後';end if;
 v_result:=public.wm_org_import(p_tenant,p_payload,true);
 insert into public.wm_org_change_plans(tenant_id,effective_on,payload,created_by) values(p_tenant,p_effective,p_payload,auth.uid()) returning id into v_id;
 return v_result||jsonb_build_object('id',v_id,'effective_on',p_effective);
end $$;
create or replace function public.wm_org_list_plans(p_tenant uuid)
returns jsonb language plpgsql stable security definer set search_path to '' as $$
begin
 if auth.uid() is null or coalesce(wm_private.my_role(p_tenant) not in ('owner','hr'),true) then raise exception '沒有組織異動查看權限' using errcode='42501';end if;
 return coalesce((select jsonb_agg(jsonb_build_object('id',id,'effective_on',effective_on,'status',status,'created_at',created_at,'processed_at',processed_at,'error',error,'units',jsonb_array_length(coalesce(payload->'units','[]')),'members',jsonb_array_length(coalesce(payload->'members','[]'))) order by created_at desc) from public.wm_org_change_plans where tenant_id=p_tenant),'[]'::jsonb);
end $$;
create or replace function public.wm_org_cancel_plan(p_tenant uuid,p_id uuid)
returns jsonb language plpgsql security definer set search_path to '' as $$
begin
 if auth.uid() is null or coalesce(wm_private.my_role(p_tenant) not in ('owner','hr'),true) then raise exception '沒有組織異動設定權限' using errcode='42501';end if;
 update public.wm_org_change_plans set status='cancelled',processed_at=clock_timestamp() where tenant_id=p_tenant and id=p_id and status='pending';
 if not found then raise exception '異動已處理或不存在';end if;
 return jsonb_build_object('cancelled',true);
end $$;
revoke all on function public.wm_org_plan_change(uuid,date,jsonb),public.wm_org_list_plans(uuid),public.wm_org_cancel_plan(uuid,uuid) from public,anon;
grant execute on function public.wm_org_plan_change(uuid,date,jsonb),public.wm_org_list_plans(uuid),public.wm_org_cancel_plan(uuid,uuid) to authenticated;

create or replace function wm_private.apply_due_org_plans()
returns integer language plpgsql security definer set search_path to '' as $$
declare p public.wm_org_change_plans%rowtype;v_sub text:=current_setting('request.jwt.claim.sub',true);v_claims text:=current_setting('request.jwt.claims',true);n integer:=0;
begin
 for p in select * from public.wm_org_change_plans where status='pending' and effective_on<=(now() at time zone 'Asia/Taipei')::date order by effective_on,created_at,id for update skip locked loop
  begin
   perform set_config('request.jwt.claim.sub',p.created_by::text,true);
   perform set_config('request.jwt.claims',jsonb_build_object('sub',p.created_by,'role','authenticated')::text,true);
   perform wm_private.org_import_merge(p.tenant_id,p.payload);
   update public.wm_org_change_plans set status='applied',processed_at=clock_timestamp(),error=null where id=p.id;n:=n+1;
  exception when others then
   update public.wm_org_change_plans set status='failed',processed_at=clock_timestamp(),error=left(sqlerrm,300) where id=p.id;
  end;
  perform set_config('request.jwt.claim.sub',coalesce(v_sub,''),true);perform set_config('request.jwt.claims',coalesce(v_claims,''),true);
 end loop;
 return n;
end $$;
revoke all on function wm_private.apply_due_org_plans() from public,anon,authenticated;
-- Existing pg_cron is UTC; 16:00 UTC is the next calendar day at 00:00 in Taiwan.
select cron.schedule('wm-org-effective-date','0 16 * * *','select wm_private.apply_due_org_plans();');
