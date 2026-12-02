-- Hosted Postgres such as Supabase exposes the public schema through an automatic REST API.
-- Turn on row-level security with no policies so that API sees nothing; the Pollution Board
-- server connects as the table owner, which RLS does not restrict.
DO $$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['regions','users','test_types','txn_counters','transactions','sub_transactions',
                           'reprint_requests','media','label_prints','custody_events','lab_receipts']
  LOOP
    EXECUTE format('ALTER TABLE %I ENABLE ROW LEVEL SECURITY', t);
  END LOOP;
END $$;
