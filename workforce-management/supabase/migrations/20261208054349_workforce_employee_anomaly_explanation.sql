ALTER TABLE public.wm_attendance_anomalies ADD COLUMN IF NOT EXISTS employee_note text NOT NULL DEFAULT '', ADD COLUMN IF NOT EXISTS employee_noted_at timestamptz;
CREATE OR REPLACE FUNCTION public.wm_explain_attendance_anomaly(p_id uuid,p_note text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $fn$
DECLARE v_case public.wm_attendance_anomalies%rowtype; v_note text:=trim(coalesce(p_note,''));
BEGIN
 IF auth.uid() IS NULL OR length(v_note) NOT BETWEEN 3 AND 500 THEN RAISE EXCEPTION '請登入並填寫 3～500 字說明'; END IF;
 SELECT a.* INTO v_case FROM public.wm_attendance_anomalies a
 JOIN public.wm_members m ON m.tenant_id=a.tenant_id AND m.id=a.member_id
 WHERE a.id=p_id AND m.user_id=auth.uid() AND m.status='active' FOR UPDATE OF a;
 IF NOT FOUND THEN RAISE EXCEPTION '只能說明本人的出勤異常' USING errcode='42501'; END IF;
 IF v_case.status<>'open' THEN RAISE EXCEPTION '此案件已結案'; END IF;
 UPDATE public.wm_attendance_anomalies SET employee_note=v_note,employee_noted_at=clock_timestamp() WHERE id=p_id;
 INSERT INTO public.wm_audit(tenant_id,actor_id,action,target_type,target_id,details)
 VALUES(v_case.tenant_id,auth.uid(),'attendance_anomaly_explained','anomaly',p_id,jsonb_build_object('submitted',true));
 RETURN jsonb_build_object('id',p_id,'status','open');
END $fn$;
REVOKE ALL ON FUNCTION public.wm_explain_attendance_anomaly(uuid,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.wm_explain_attendance_anomaly(uuid,text) TO authenticated;
NOTIFY pgrst,'reload schema';
