-- Finalize database dispatcher only; existing LINE identities are preserved.
do $$ begin
 if exists(select 1 from cron.job where jobname='wm-workforce-line-outbox') then perform cron.unschedule('wm-workforce-line-outbox'); end if;
 if coalesce(length(wm_private.wm_line_token()),0)>0 then perform wm_private.wm_line_activate(); end if;
end $$;
-- Retire the legacy service-role notification endpoints so old Edge code cannot claim new jobs.
revoke execute on function public.wm_line_claim(uuid,int),public.wm_line_ack(uuid,boolean,text),public.wm_line_pending_tenants(int) from service_role;
notify pgrst,'reload schema';