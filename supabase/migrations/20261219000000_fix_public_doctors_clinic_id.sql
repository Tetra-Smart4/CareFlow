-- Add clinic_id to public.doctors for booking RPC compatibility
alter table if exists public.doctors
  add column if not exists clinic_id uuid;

do $$
begin
  if exists (
    select 1 from information_schema.tables
    where table_schema = 'public' and table_name = 'clinic_doctors'
  ) and exists (
    select 1 from information_schema.tables
    where table_schema = 'public' and table_name = 'doctors'
  ) then
    update public.doctors d
    set clinic_id = cd.clinic_id
    from public.clinic_doctors cd
    where cd.doctor_id = d.id
      and d.clinic_id is null
      and cd.clinic_id is not null;
  end if;
end $$;

notify pgrst, 'reload schema';
