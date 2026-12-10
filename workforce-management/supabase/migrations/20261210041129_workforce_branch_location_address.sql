alter table public.wm_branches add column if not exists address text;
comment on column public.wm_branches.address is 'Actual street address; separate from the workplace display name.';
notify pgrst, 'reload schema';
