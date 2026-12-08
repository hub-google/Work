-- Organization schedule visibility, independent of management permissions.
alter table public.wm_departments add column if not exists parent_department_id uuid references public.wm_departments(id) on delete set null;
alter table public.wm_attendance_rules add column if not exists org_schedule_scope integer not null default 0 check (org_schedule_scope between -2 and 10);
create index if not exists wm_departments_parent_idx on public.wm_departments(tenant_id,parent_department_id);
create or replace function wm_private.guard_department_parent()
returns trigger language plpgsql set search_path to '' as $$
begin
 if new.parent_department_id is null then return new; end if;
 perform 1 from public.wm_tenants where id=new.tenant_id for update;
 if not exists(select 1 from public.wm_departments d where d.id=new.parent_department_id and d.tenant_id=new.tenant_id) then
  raise exception '上級單位必須屬於同一企業';
 end if;
 if exists(with recursive ancestors(id) as (
  select new.parent_department_id
  union select d.parent_department_id from public.wm_departments d join ancestors a on d.id=a.id where d.tenant_id=new.tenant_id and d.parent_department_id is not null
 ) select 1 from ancestors where id=new.id) then raise exception '不可形成循環組織'; end if;
 return new;
end $$;
revoke all on function wm_private.guard_department_parent() from public,anon,authenticated;
drop trigger if exists wm_department_parent_guard on public.wm_departments;
create trigger wm_department_parent_guard before insert or update of parent_department_id,tenant_id on public.wm_departments for each row execute function wm_private.guard_department_parent();
create or replace function public.wm_set_org_schedule_scope(p_tenant uuid,p_scope integer)
returns jsonb language plpgsql security definer set search_path to '' as $$
begin
 if auth.uid() is null or coalesce(wm_private.my_role(p_tenant) not in ('owner','hr'),true) then raise exception '只有企業負責人或人資可以設定班表範圍' using errcode='42501';end if;
 if p_scope is null or p_scope not between -2 and 10 then raise exception '班表範圍無效';end if;
 insert into public.wm_attendance_rules(tenant_id,org_schedule_scope) values(p_tenant,p_scope)
 on conflict(tenant_id) do update set org_schedule_scope=excluded.org_schedule_scope,updated_at=clock_timestamp();
 return jsonb_build_object('scope',p_scope);
end $$;
revoke all on function public.wm_set_org_schedule_scope(uuid,integer) from public,anon;
grant execute on function public.wm_set_org_schedule_scope(uuid,integer) to authenticated;
create or replace function public.wm_set_department_parent(p_tenant uuid,p_department uuid,p_parent uuid)
returns jsonb language plpgsql security definer set search_path to '' as $$
begin
 if auth.uid() is null or coalesce(wm_private.my_role(p_tenant) not in ('owner','hr'),true) then raise exception '只有企業負責人或人資可以設定組織' using errcode='42501';end if;
 perform 1 from public.wm_tenants where id=p_tenant for update;
 update public.wm_departments set parent_department_id=p_parent where tenant_id=p_tenant and id=p_department;
 if not found then raise exception '找不到組織單位';end if;
 return jsonb_build_object('saved',true);
end $$;
revoke all on function public.wm_set_department_parent(uuid,uuid,uuid) from public,anon;
grant execute on function public.wm_set_department_parent(uuid,uuid,uuid) to authenticated;
create or replace function public.wm_employee_schedule(p_tenant uuid,p_week date,p_view text)
returns jsonb language plpgsql stable security definer set search_path to '' as $$
declare v_member public.wm_members%rowtype; v_scope integer; v_root uuid; v_parent uuid; v_label text; v_rows jsonb;
begin
 if auth.uid() is null then raise exception '請先登入' using errcode='42501';end if;
 select * into v_member from public.wm_members where tenant_id=p_tenant and user_id=auth.uid() and status='active' order by id limit 1;
 if not found then raise exception '非本企業在職員工' using errcode='42501';end if;
 if p_week is null or p_week not between date '2000-01-01' and date '2150-12-31' or p_view is null or p_view not in ('mine','org') then raise exception '班表查詢參數無效';end if;
 v_scope:=coalesce((select org_schedule_scope from public.wm_attendance_rules where tenant_id=p_tenant),0);
 if p_view='mine' then v_scope:=-2;end if;
 if v_scope>=0 then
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
