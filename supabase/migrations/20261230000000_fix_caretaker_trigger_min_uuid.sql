-- Patch MIN/MAX(p.id) -> MIN/MAX(p.id::text)::uuid in careflow_sync_emergency_contact_link()
-- Safe and idempotent on both fresh databases and already-patched live databases.
DO $$
DECLARE
  v_oid oid;
  v_def text;
  v_new_def text;
BEGIN
  FOR v_oid IN
    SELECT p.oid
    FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public'
      AND p.proname = 'careflow_sync_emergency_contact_link'
  LOOP
    v_def := pg_get_functiondef(v_oid);
    v_new_def := regexp_replace(
      v_def,
      '\m(MIN|MAX)\s*\(\s*(p\.id)\s*\)',
      '\1(\2::text)::uuid',
      'gi'
    );
    IF v_new_def <> v_def THEN
      EXECUTE v_new_def;
    END IF;
  END LOOP;
END $$;
