CREATE OR REPLACE FUNCTION wm_private.scan_attendance_core(p_tenant uuid,p_from date,p_to date)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $fn$
DECLARE v_shift public.wm_shifts%rowtype;v_in timestamptz;v_out timestamptz;
 v_grace int;v_sla int;v_cases int:=0;v_checked int:=0;
BEGIN
 IF p_from IS NULL OR p_to IS NULL OR p_to<p_from OR p_to>p_from+30 THEN
  RAISE EXCEPTION '一次最多檢查連續 31 天';END IF;
 SELECT coalesce(grace_minutes,5),coalesce(anomaly_sla_hours,48)
 INTO v_grace,v_sla FROM public.wm_attendance_rules WHERE tenant_id=p_tenant;
 v_grace:=coalesce(v_grace,5);v_sla:=coalesce(v_sla,48);
 FOR v_shift IN SELECT * FROM public.wm_shifts
  WHERE tenant_id=p_tenant AND status='published' AND ends_at<clock_timestamp()
   AND (auth.uid() IS NULL OR wm_private.member_visible(p_tenant,member_id))
   AND (starts_at AT TIME ZONE 'Asia/Taipei')::date BETWEEN p_from AND p_to
   ORDER BY starts_at,id LIMIT 2000
 LOOP
  -- Approved full-shift leave is an absence of work, not an unexcused missed punch.
  IF EXISTS(SELECT 1 FROM public.wm_requests r
    WHERE r.tenant_id=p_tenant AND r.member_id=v_shift.member_id
    AND r.kind='leave' AND r.status='approved'
    AND r.starts_at<=v_shift.starts_at AND r.ends_at>=v_shift.ends_at)
  THEN CONTINUE;END IF;
  v_checked:=v_checked+1;
  SELECT min(p.punched_at) INTO v_in FROM public.wm_punches p
   WHERE p.tenant_id=p_tenant AND p.member_id=v_shift.member_id AND p.kind='IN'
    AND p.punched_at BETWEEN v_shift.starts_at-interval '4 hours' AND v_shift.ends_at;
  SELECT max(p.punched_at) INTO v_out FROM public.wm_punches p
   WHERE p.tenant_id=p_tenant AND p.member_id=v_shift.member_id AND p.kind='OUT'
    AND p.punched_at BETWEEN v_shift.starts_at AND v_shift.ends_at+interval '6 hours';
  IF v_in IS NULL THEN
    IF wm_private.record_attendance_anomaly(p_tenant,v_shift.member_id,v_shift.id,'missing_in',
      v_shift.starts_at,NULL,0,v_sla) THEN v_cases:=v_cases+1;END IF;
  ELSIF v_in>v_shift.starts_at+make_interval(mins:=v_grace) THEN
    IF wm_private.record_attendance_anomaly(p_tenant,v_shift.member_id,v_shift.id,'late',
      v_shift.starts_at,v_in,floor(extract(epoch FROM v_in-v_shift.starts_at)/60)::int,v_sla)
    THEN v_cases:=v_cases+1;END IF;
  END IF;
  IF v_out IS NULL THEN
    IF wm_private.record_attendance_anomaly(p_tenant,v_shift.member_id,v_shift.id,'missing_out',
     v_shift.ends_at,NULL,0,v_sla) THEN v_cases:=v_cases+1;END IF;
  ELSIF v_out<v_shift.ends_at-make_interval(mins:=v_grace) THEN
    IF wm_private.record_attendance_anomaly(p_tenant,v_shift.member_id,v_shift.id,'early',
     v_shift.ends_at,v_out,floor(extract(epoch FROM v_shift.ends_at-v_out)/60)::int,v_sla)
    THEN v_cases:=v_cases+1;END IF;
  END IF;
 END LOOP;
 RETURN jsonb_build_object('checked_shifts',v_checked,'created_anomalies',v_cases,
 'from',p_from,'through',p_to);
END $fn$;
CREATE OR REPLACE FUNCTION public.wm_resolve_attendance_anomaly(p_id uuid,p_note text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $fn$
DECLARE v_case public.wm_attendance_anomalies%rowtype;
BEGIN
 SELECT * INTO v_case FROM public.wm_attendance_anomalies WHERE id=p_id FOR UPDATE;
 IF NOT FOUND OR auth.uid() IS NULL OR NOT wm_private.can_manage(v_case.tenant_id)
 OR NOT wm_private.member_visible(v_case.tenant_id,v_case.member_id)
 THEN RAISE EXCEPTION '沒有異常結案權限' USING errcode='42501';END IF;
 IF v_case.status<>'open' THEN RAISE EXCEPTION '此異常已處理';END IF;
 IF length(trim(coalesce(p_note,''))) NOT BETWEEN 3 AND 500 THEN
  RAISE EXCEPTION '請填寫具體的結案原因（3～500 字）';END IF;
 UPDATE public.wm_attendance_anomalies SET status='resolved',resolved_at=clock_timestamp(),
 resolved_by=auth.uid(),resolution_note=trim(p_note) WHERE id=p_id;
 INSERT INTO public.wm_audit(tenant_id,actor_id,action,target_type,target_id,details)
 VALUES(v_case.tenant_id,auth.uid(),'attendance_anomaly_resolved','anomaly',p_id,
 jsonb_build_object('note',trim(p_note)));
 RETURN jsonb_build_object('id',p_id,'status','resolved');
END $fn$;
CREATE OR REPLACE FUNCTION public.wm_refresh_attendance(p_tenant uuid,p_from date,p_to date)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $fn$
BEGIN
 IF auth.uid() IS NULL OR NOT EXISTS(SELECT 1 FROM public.wm_members m WHERE m.tenant_id=p_tenant AND m.user_id=auth.uid() AND m.status='active') THEN
  RAISE EXCEPTION '沒有查詢出勤異常權限' USING errcode='42501';
 END IF;
 RETURN wm_private.scan_attendance_core(p_tenant,p_from,p_to);
END $fn$;
REVOKE ALL ON FUNCTION public.wm_refresh_attendance(uuid,date,date) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.wm_refresh_attendance(uuid,date,date) TO authenticated;
REVOKE ALL ON FUNCTION wm_private.scan_attendance_core(uuid,date,date) FROM PUBLIC,anon,authenticated;
NOTIFY pgrst,'reload schema';
