-- Enterprise-level optional rest punches. Existing punch history is immutable.
alter table public.wm_attendance_rules add column if not exists break_punch_enabled boolean not null default false;

create or replace function public.wm_set_break_punch_enabled(p_tenant uuid,p_enabled boolean)
returns jsonb language plpgsql security definer set search_path to '' as $$
begin
 if auth.uid() is null or coalesce(wm_private.my_role(p_tenant) not in ('owner','hr'),true) then
  raise exception '只有企業負責人或人資可以設定休息打卡' using errcode='42501';
 end if;
 if p_enabled is null then raise exception '請選擇是否啟用休息打卡'; end if;
 insert into public.wm_attendance_rules(tenant_id,break_punch_enabled)
 values(p_tenant,p_enabled)
 on conflict(tenant_id) do update set break_punch_enabled=excluded.break_punch_enabled,updated_at=clock_timestamp();
 insert into public.wm_audit(tenant_id,actor_id,action,target_type,details)
 values(p_tenant,auth.uid(),'break_punch_rule_saved','tenant',jsonb_build_object('enabled',p_enabled));
 return jsonb_build_object('enabled',p_enabled);
end $$;
revoke all on function public.wm_set_break_punch_enabled(uuid,boolean) from public,anon;
grant execute on function public.wm_set_break_punch_enabled(uuid,boolean) to authenticated;

create or replace function wm_private.guard_break_punch_enabled()
returns trigger language plpgsql set search_path to '' as $$
begin
 if new.kind in ('BREAK_START','BREAK_END') and not coalesce(
 (select r.break_punch_enabled from public.wm_attendance_rules r where r.tenant_id=new.tenant_id),false)
 then raise exception '企業尚未啟用休息打卡' using errcode='23514'; end if;
 return new;
end $$;
revoke all on function wm_private.guard_break_punch_enabled() from public,anon,authenticated;
drop trigger if exists wm_guard_break_punch_enabled on public.wm_punches;
-- AFTER INSERT checks only new rows, preserving ON CONFLICT idempotent replays.
create trigger wm_guard_break_punch_enabled after insert on public.wm_punches
for each row execute function wm_private.guard_break_punch_enabled();
