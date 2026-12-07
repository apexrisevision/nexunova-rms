-- 20261207e: the SAF refuses a nominee CNIC that is not 13 digits. Rashid hit "Please fix the errors above" on Edit Sale
-- of SAL-2026-0032 (GF-115): SAF-0040 had "Shakar Khan" typed in Nominee CNIC and the sale took it. Only _saf_problems
-- changes (the list of things a form must fix before submit); an empty nominee CNIC is still allowed.

CREATE OR REPLACE FUNCTION public._saf_problems(f jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE p jsonb := '[]'::jsonb; v_cnic text := public._saf_digits(f->>'buyer_cnic');
BEGIN
  IF NULLIF(btrim(f->>'buyer_name'), '') IS NULL THEN p := p || '"Buyer name is required."'; END IF;
  IF NULLIF(btrim(f->>'buyer_father'), '') IS NULL OR NULLIF(f->>'buyer_relation', '') IS NULL THEN
    p := p || '"Father / husband name (S/O, D/O or W/O) is required."'; END IF;
  IF length(v_cnic) <> 13 THEN p := p || '"CNIC must be 13 digits."'; END IF;
  IF length(public._saf_digits(f->>'buyer_phone')) < 10 THEN p := p || '"Buyer phone is required."'; END IF;
  IF NULLIF(btrim(f->>'buyer_photo_url'), '') IS NULL THEN p := p || '"Add the buyer''s photo."'; END IF;
  IF NULLIF(btrim(f#>>'{nominee,name}'), '') IS NOT NULL AND NULLIF(btrim(f->>'nominee_photo_url'), '') IS NULL THEN
    p := p || '"Add the nominee''s photo, or leave the nominee empty."'; END IF;
  IF NULLIF(btrim(f#>>'{nominee,name}'), '') IS NOT NULL AND NULLIF(btrim(f#>>'{nominee,address}'), '') IS NULL THEN
    p := p || '"Add the nominee''s address, or leave the nominee empty."'; END IF;
  -- 20261207e: a nominee CNIC, when given, is a CNIC (SAF-0040 carried a name, 'Shakar Khan', to SAL-2026-0032)
  IF NULLIF(btrim(f#>>'{nominee,cnic}'), '') IS NOT NULL AND length(public._saf_digits(f#>>'{nominee,cnic}')) <> 13 THEN
    p := p || '"Nominee CNIC must be 13 digits (a name goes in Nominee name). Leave it empty if you do not have it."'; END IF;
  IF NULLIF(f->>'agent_id', '') IS NULL THEN p := p || '"Pick the agent who sold it."'; END IF;
  IF NULLIF(f->>'plan_type', '') IS NULL THEN p := p || '"Pick a payment plan."'; END IF;
  IF abs(COALESCE((f->>'schedule_total')::numeric, 0) - COALESCE((f->>'net_price')::numeric, 0)) > 1 THEN
    p := p || to_jsonb('The schedule adds up to ' || to_char(COALESCE((f->>'schedule_total')::numeric, 0), 'FM999,999,999,990')
                       || ', not the net price ' || to_char(COALESCE((f->>'net_price')::numeric, 0), 'FM999,999,999,990') || '.');
  END IF;
  IF COALESCE((f->>'net_price')::numeric, 0) <= 0 THEN p := p || '"The unit has no price."'; END IF;
  IF COALESCE((f->>'discount_amount')::numeric, 0) > 0 AND NULLIF(btrim(f->>'discount_reason'), '') IS NULL
     AND COALESCE((f->>'discount_beyond_standard')::boolean, false) THEN
    p := p || '"A discount beyond the plan needs a reason."'; END IF;
  IF COALESCE((f->>'commission_pct')::numeric, 0) IS DISTINCT FROM COALESCE((f->>'commission_standard_pct')::numeric, 0)
     AND NULLIF(btrim(f->>'commission_reason'), '') IS NULL THEN
    p := p || '"A commission different from the standard needs a reason."'; END IF;
  IF NULLIF(btrim(f->>'reservation_buyer_name'), '') IS NOT NULL
     AND lower(btrim(f->>'reservation_buyer_name')) <> lower(btrim(COALESCE(f->>'buyer_name', '')))
     AND NULLIF(btrim(f->>'buyer_name_reason'), '') IS NULL THEN
    p := p || '"The buyer is not the name on the hold. Say why."'; END IF;
  RETURN p;
END $function$;
