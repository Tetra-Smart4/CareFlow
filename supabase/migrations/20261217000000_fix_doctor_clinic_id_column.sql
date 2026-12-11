-- Fix column d.clinic_id does not exist in booking RPCs
alter table if exists public.careflow_doctors
  add column if not exists clinic_id uuid;

do $$
begin
  if exists (
    select 1 from information_schema.tables
    where table_schema = 'public' and table_name = 'careflow_doctor_clinic_links'
  ) and exists (
    select 1 from information_schema.tables
    where table_schema = 'public' and table_name = 'careflow_doctors'
  ) then
    update public.careflow_doctors d
    set clinic_id = l.clinic_id
    from public.careflow_doctor_clinic_links l
    where l.doctor_id = d.id
      and d.clinic_id is null
      and l.clinic_id is not null;
  end if;
end $$;

notify pgrst, 'reload schema';
