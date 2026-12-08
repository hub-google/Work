GRANT SELECT (org_managed_unit_ids,org_review_enabled,org_secondary_unit_ids,org_review_kinds) ON public.wm_members TO authenticated;
NOTIFY pgrst,'reload schema';
