
-- Work-only LINE gateway: staged; old dispatcher stays active until Vault provisioning.
create table if not exists wm_private.wm_line_runtime (singleton boolean primary key default true check(singleton), enabled boolean not null default false);
insert into wm_private.wm_line_runtime(singleton) values(true) on conflict do nothing;
create table if not exists wm_private.wm_line_requests (
 delivery_id uuid primary key references public.wm_line_deliveries(id) on delete cascade,
 request_id bigint not null unique, submitted_at timestamptz not null default clock_timestamp()
);
revoke all on wm_private.wm_line_runtime,wm_private.wm_line_requests from public,anon,authenticated;
create or replace function wm_private.wm_line_token() returns text language sql stable security definer set search_path='' as $$
 select decrypted_secret from vault.decrypted_secrets where name='workforce_line_oa_token' limit 1
$$;
create or replace function wm_private.wm_line_ready() returns boolean language sql stable security definer set search_path='' as $$
 select coalesce((select enabled from wm_private.wm_line_runtime where singleton),false) and coalesce(length(wm_private.wm_line_token()),0)>0
$$;
create or replace function public.wm_line_config() returns jsonb language sql stable security definer set search_path='' as $$
 select jsonb_build_object('mode','platform','liffId','2012346974-bmC3fZuf','loginConfigured',true,
 'miniLiffId','2012649404-nz3TBQdG','miniConfigured',true,'messagingConfigured',wm_private.wm_line_ready(),
 'miniEnvironments',jsonb_build_object('developing',jsonb_build_object('liffId','2012649404-nz3TBQdG','configured',true),
 'review',jsonb_build_object('liffId','2012649405-ADWLM7h9','configured',true),
 'published',jsonb_build_object('liffId','2012649406-KzlLEZT6','configured',true)))
$$;
create or replace function wm_private.wm_line_verify(p_token text,p_channel text) returns text language plpgsql security definer set search_path='' as $$
declare r private.http_response; v jsonb;
begin
 if p_token is null or length(p_token) not between 1 and 5000 or p_channel not in ('2012346974','2012649404','2012649405','2012649406') then raise exception 'LINE_ID_TOKEN_INVALID'; end if;
 perform set_config('http.curlopt_timeout_ms','4000',true);
 r:=private.http_post('https://api.line.me/oauth2/v2.1/verify',jsonb_build_object('id_token',p_token,'client_id',p_channel));
 if r.status<>200 then raise exception 'LINE_ID_TOKEN_INVALID'; end if;
 v:=r.content::jsonb;
 if v->>'aud' is distinct from p_channel or coalesce(v->>'sub','') !~ '^U[0-9a-fA-F]{32}$' or coalesce((v->>'exp')::numeric,0)<=extract(epoch from clock_timestamp()) then raise exception 'LINE_IDENTITY_INVALID'; end if;
 return v->>'sub';
end $$;
create or replace function wm_private.wm_line_oa(p_method text,p_path text) returns jsonb language plpgsql security definer set search_path='' as $$
declare r private.http_response; token text:=wm_private.wm_line_token();
begin
 if token is null or p_method not in ('GET','POST','DELETE') or p_path !~ '^(richmenu/list|richmenu/richmenu-[0-9a-f]{32}|user/U[0-9a-fA-F]{32}/richmenu(/richmenu-[0-9a-f]{32})?)$' then raise exception 'LINE_MENU_UNAVAILABLE'; end if;
 perform set_config('http.curlopt_timeout_ms','2500',true);
 r:=private.http((p_method::private.http_method,'https://api.line.me/v2/bot/'||p_path,array[row('Authorization','Bearer '||token)::private.http_header],null,null)::private.http_request);
 if r.status=404 then return null; end if;
 if r.status not between 200 and 299 then raise exception 'LINE_MENU_UNAVAILABLE'; end if;
 return coalesce(nullif(r.content,'')::jsonb,'{}'::jsonb);
end $$;
create or replace function wm_private.wm_line_menu(p_sub text,p_role text,p_remove boolean default false) returns boolean language plpgsql security definer set search_path='' as $$
declare path text:='user/'||p_sub||'/richmenu'; current_id text; desired text; menus jsonb; old jsonb;
begin
 current_id:=wm_private.wm_line_oa('GET',path)->>'richMenuId';
 if p_remove then
  if current_id is null then return true; end if;
  old:=wm_private.wm_line_oa('GET','richmenu/'||current_id);
  if old->>'name' like '工作怪獸-%' then perform wm_private.wm_line_oa('DELETE',path); end if;
  return true;
 end if;
 menus:=wm_private.wm_line_oa('GET','richmenu/list');
 select x->>'richMenuId' into desired from jsonb_array_elements(coalesce(menus->'richmenus','[]'::jsonb)) x
 where x->>'name'='工作怪獸-published-'||case when p_role in ('owner','hr','manager') then 'manager' else 'employee' end||'-v2'
 and x->>'richMenuId' ~ '^richmenu-[0-9a-f]{32}$'
 and jsonb_typeof(x->'areas')='array' and jsonb_array_length(x->'areas')=6
 and not exists(select 1 from jsonb_array_elements(x->'areas') a where a->'action'->>'type' is distinct from 'uri' or coalesce(a->'action'->>'uri','') not like 'https://miniapp.line.me/2012649406-KzlLEZT6?tab=%') limit 1;
 if desired is null then return false; end if;
 if current_id=desired then return true; end if;
 if current_id is not null then old:=wm_private.wm_line_oa('GET','richmenu/'||current_id); if old is not null and coalesce(old->>'name','') not like '工作怪獸-%' then return false; end if; end if;
 perform wm_private.wm_line_oa('POST',path||'/'||desired);
 return (wm_private.wm_line_oa('GET',path)->>'richMenuId')=desired;
exception when others then return false;
end $$;
create or replace function wm_private.wm_line_start() returns void language plpgsql security definer set search_path='' as $$
begin
 if not wm_private.wm_line_ready() then return; end if;
 perform pg_advisory_xact_lock(681225,1);
 if not exists(select 1 from cron.job where jobname='wm-line-event-worker' and active) then
 perform cron.schedule('wm-line-event-worker','* * * * *','select wm_private.wm_line_worker()'); end if;
end $$;
create or replace function wm_private.wm_line_wake() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if new.status='pending' then perform wm_private.wm_line_start(); end if;
 return new;
end $$;
drop trigger if exists wm_line_wake_worker on public.wm_line_deliveries;
create trigger wm_line_wake_worker after insert on public.wm_line_deliveries for each row execute function wm_private.wm_line_wake();
create or replace function wm_private.wm_line_worker() returns jsonb language plpgsql security definer set search_path='' as $$
declare j record; response record; token text; rid bigint; ok boolean; reason text; sent int:=0; failed int:=0; queued int:=0;
begin
 if not pg_try_advisory_xact_lock(681225,2) then return jsonb_build_object('busy',true); end if;
 if not wm_private.wm_line_ready() then return jsonb_build_object('disabled',true); end if;
 token:=wm_private.wm_line_token();
 -- Confirm HTTP results, not merely queue acceptance. Same retry key prevents duplicate LINE pushes.
 for j in select q.*,d.attempts from wm_private.wm_line_requests q join public.wm_line_deliveries d on d.id=q.delivery_id order by q.submitted_at limit 100 loop
  select * into response from net._http_response where id=j.request_id;
  if not found and j.submitted_at>clock_timestamp()-interval '2 minutes' then continue; end if;
  ok:=coalesce(response.status_code between 200 and 299,false) or (coalesce(response.status_code=409,false) and exists(select 1 from jsonb_each_text(coalesce(response.headers,'{}'::jsonb)) h where lower(h.key)='x-line-accepted-request-id'));
  reason:=case when ok then null when response.status_code is null then 'LINE_NETWORK_ERROR' else 'LINE_HTTP_'||response.status_code end;
  update public.wm_line_deliveries set status=case when ok then 'sent' else 'failed' end, sent_at=case when ok then clock_timestamp() end,
   last_error_code=reason,next_attempt_at=clock_timestamp()+make_interval(mins=>case when j.attempts<=1 then 1 else 5 end) where id=j.delivery_id and status='sending';
  delete from wm_private.wm_line_requests where delivery_id=j.delivery_id;
  if ok then sent:=sent+1; else failed:=failed+1; end if;
 end loop;
 update public.wm_line_deliveries d set status='skipped',last_error_code='LINE_RECIPIENT_UNAVAILABLE' where d.status in ('pending','failed') and d.attempts<3 and
 not exists(select 1 from public.wm_line_links l join public.wm_members m on m.id=l.member_id and m.tenant_id=l.tenant_id and m.user_id=l.user_id join public.wm_tenants t on t.id=l.tenant_id
 where l.tenant_id=d.tenant_id and l.member_id=d.member_id and l.mode=d.mode and l.revoked_at is null and m.status='active' and not t.is_demo);
 for j in select d.id,d.attempts,l.line_sub,n.title,n.body from public.wm_line_deliveries d join public.wm_notifications n on n.id=d.notification_id and n.tenant_id=d.tenant_id
 join public.wm_line_links l on l.tenant_id=d.tenant_id and l.member_id=d.member_id and l.mode=d.mode and l.revoked_at is null
 join public.wm_members m on m.tenant_id=l.tenant_id and m.id=l.member_id and m.user_id=l.user_id and m.status='active'
 join public.wm_tenants t on t.id=d.tenant_id and not t.is_demo
 where d.status in ('pending','failed') and d.attempts<3 and d.next_attempt_at<=clock_timestamp() and n.created_at>clock_timestamp()-interval '14 days'
 order by d.next_attempt_at,d.created_at limit 10 for update of d skip locked loop
  rid:=net.http_post(url=>'https://api.line.me/v2/bot/message/push',body=>jsonb_build_object('to',j.line_sub,'messages',jsonb_build_array(jsonb_build_object('type','text','text',left(j.title||chr(10)||coalesce(j.body,''),4500)))),headers=>jsonb_build_object('Content-Type','application/json','Authorization','Bearer '||token,'X-Line-Retry-Key',j.id::text),timeout_milliseconds=>8000);
  update public.wm_line_deliveries set status='sending',attempts=attempts+1,last_attempt_at=clock_timestamp() where id=j.id;
  insert into wm_private.wm_line_requests(delivery_id,request_id) values(j.id,rid);
  queued:=queued+1;
 end loop;
 perform pg_advisory_xact_lock(681225,1);
 if not exists(select 1 from wm_private.wm_line_requests) and not exists(select 1 from public.wm_line_deliveries d join public.wm_notifications n on n.id=d.notification_id where d.status in ('pending','failed') and d.attempts<3 and n.created_at>clock_timestamp()-interval '14 days') then
  if exists(select 1 from cron.job where jobname='wm-line-event-worker') then perform cron.unschedule('wm-line-event-worker'); end if;
 end if;
 return jsonb_build_object('queued',queued,'sent',sent,'failed',failed);
end $$;
create or replace function public.wm_line_action(p_input jsonb) returns jsonb language plpgsql security definer set search_path='' as $$
declare actor uuid:=auth.uid(); tenant uuid; m public.wm_members%rowtype; l public.wm_line_links%rowtype; action text:=p_input->>'action'; ch text; sub text; synced boolean:=false;
begin
 if actor is null then raise exception 'AUTH_REQUIRED' using errcode='42501'; end if;
 tenant:=(p_input->>'tenant_id')::uuid;
 select * into m from public.wm_members where tenant_id=tenant and user_id=actor and status='active' limit 1;
 if not found or not exists(select 1 from public.wm_tenants where id=tenant and not is_demo) then raise exception 'NO_ACTIVE_MEMBERSHIP' using errcode='42501'; end if;
 select * into l from public.wm_line_links where tenant_id=tenant and member_id=m.id and user_id=actor and revoked_at is null;
 if action='status' then return public.wm_line_config()||jsonb_build_object('linked',l.id is not null,'verifiedAt',l.verified_at,'mode',coalesce(l.mode,'platform')); end if;
 if action='flush' then
  if m.role is null or m.role not in ('owner','hr') then raise exception 'MANAGER_PERMISSION_REQUIRED' using errcode='42501'; end if;
  if not wm_private.wm_line_ready() then raise exception 'LINE_MESSAGING_NOT_CONFIGURED'; end if;
  if exists(select 1 from public.wm_line_deliveries where tenant_id=tenant and status in ('pending','failed') and attempts<3) then perform wm_private.wm_line_start(); end if;
  return jsonb_build_object('queued',true);
 end if;
 if action='unbind' then
  update public.wm_line_links set revoked_at=clock_timestamp() where tenant_id=tenant and member_id=m.id and user_id=actor and revoked_at is null;
  if l.id is not null and wm_private.wm_line_ready() then perform wm_private.wm_line_menu(l.line_sub,m.role,true); end if;
  return jsonb_build_object('linked',false);
 end if;
 if action not in ('bind','sync_menu') or action is null then raise exception 'UNKNOWN_ACTION'; end if;
 if action='sync_menu' and p_input->>'channel_env' is distinct from 'published' then return jsonb_build_object('menuSynced',false); end if;
 if action='sync_menu' then ch:='2012649406';
 elsif coalesce(p_input->>'channel_type','login')='login' then ch:='2012346974';
 elsif p_input->>'channel_type'='mini' then ch:=case coalesce(p_input->>'channel_env','developing') when 'developing' then '2012649404' when 'review' then '2012649405' when 'published' then '2012649406' end;
 end if;
 if ch is null then raise exception 'INVALID_LINE_CHANNEL_TYPE'; end if;
 sub:=wm_private.wm_line_verify(p_input->>'id_token',ch);
 if action='sync_menu' then
  if l.id is null or l.line_sub is distinct from sub then return jsonb_build_object('linked',false,'menuSynced',false); end if;
  if wm_private.wm_line_ready() then synced:=wm_private.wm_line_menu(sub,m.role,false); end if;
  return jsonb_build_object('linked',true,'menuSynced',synced);
 end if;
 -- Serialize binding for this member, recheck active membership after external validation.
 perform 1 from public.wm_members where id=m.id and tenant_id=tenant and user_id=actor and status='active' for update;
 if not found then raise exception 'NO_ACTIVE_MEMBERSHIP' using errcode='42501'; end if;
 select * into l from public.wm_line_links where tenant_id=tenant and member_id=m.id and revoked_at is null;
 if l.id is not null and (l.line_sub is distinct from sub or l.user_id is distinct from actor) then raise exception 'LINE_ACCOUNT_MISMATCH_UNBIND_FIRST'; end if;
 insert into public.wm_line_links(tenant_id,member_id,user_id,line_sub,login_channel_id,mode,verified_at,revoked_at)
 values(tenant,m.id,actor,sub,ch,'platform',clock_timestamp(),null)
 on conflict(tenant_id,member_id) do update set user_id=excluded.user_id,line_sub=excluded.line_sub,login_channel_id=excluded.login_channel_id,mode='platform',verified_at=excluded.verified_at,revoked_at=null;
 return jsonb_build_object('linked',true,'mode','platform');
end $$;
create or replace function wm_private.wm_line_activate() returns void language plpgsql security definer set search_path='' as $$
begin
 if coalesce(length(wm_private.wm_line_token()),0)=0 then raise exception 'LINE_TOKEN_NOT_CONFIGURED'; end if;
 update wm_private.wm_line_runtime set enabled=true where singleton;
 if exists(select 1 from cron.job where jobname='wm-workforce-line-outbox') then perform cron.unschedule('wm-workforce-line-outbox'); end if;
 -- Recover old dispatcher claims at cutover; retry key is preserved.
 update public.wm_line_deliveries set status='failed',next_attempt_at=clock_timestamp() where status='sending' and not exists(select 1 from wm_private.wm_line_requests q where q.delivery_id=wm_line_deliveries.id);
 if exists(select 1 from public.wm_line_deliveries where status in ('pending','failed') and attempts<3) then perform wm_private.wm_line_start(); end if;
end $$;
revoke all on function wm_private.wm_line_token(),wm_private.wm_line_ready(),wm_private.wm_line_verify(text,text),wm_private.wm_line_oa(text,text),wm_private.wm_line_menu(text,text,boolean),wm_private.wm_line_start(),wm_private.wm_line_wake(),wm_private.wm_line_worker(),wm_private.wm_line_activate() from public,anon,authenticated,service_role;
revoke all on function public.wm_line_config(),public.wm_line_action(jsonb) from public,anon,authenticated;
grant execute on function public.wm_line_config() to anon,authenticated;
grant execute on function public.wm_line_action(jsonb) to authenticated;
notify pgrst,'reload schema';
