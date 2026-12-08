-- Retire QR attendance only; historical punch and QR audit records are retained.
REVOKE EXECUTE ON FUNCTION public.wm_clock_qr(text,text,text), public.wm_issue_qr(uuid,uuid), public.wm_save_qr_setting(uuid,uuid,boolean,boolean) FROM PUBLIC, anon, authenticated;
