-- Phase 3 (slice 1): add the compliance_officer institution role.
-- ONLY an ADD VALUE: nothing in this file uses the new label, so it is safe
-- under psql -1 and inside a Lovable-wrapped transaction on PG16.
ALTER TYPE public.institution_role ADD VALUE IF NOT EXISTS 'compliance_officer';
