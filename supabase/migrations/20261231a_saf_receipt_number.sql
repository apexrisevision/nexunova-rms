-- 20261231a: payments made from an approved SAF carry the receipt (token) number
-- (Rashid, 31-Dec-2026).
--
-- _saf_make_sale recorded every "received before the sale" payment with no
-- manual_number, so a search by R# in Receipts found nothing.
--
-- a. _nf_receipt_no: the one rule. manual_no when it is a receipt-book number
--    ("281", "365-B"); else the first "Token #n" / "Receipt #n" in the narration (older
--    vouchers have manual_no "CRV-0045" and "Token #179" in words); else NULL. A bare #n is
--    not taken: JV-0095 (the LG-10 corridor shift) names other buyers' tokens, and LG-11
--    would have been given #303.
-- b. _saf_money puts it on every receipt as token_no.
-- c. _saf_make_sale passes it as p_manual_number.
-- d. Back-fill: only manual_number, only where it is NULL. A payment whose voucher
--    has no number (QuickBooks history, "token # to be given") stays empty.
--    Three are set by name: PAY-2612-0007 (LG-13) = 330, from its own note; PAY-2611-0033
--    and PAY-2611-0035 (FF-108, FF-184) = 138/140, as JV-0066 covers both tokens.
-- e. Every plain draft is refreshed once, so its receipts show token_no.
-- Amounts, dates, statuses and the schedule are not touched.
-- b and c are the live definitions of 31-Dec-2026 with only the marked lines changed.

CREATE OR REPLACE FUNCTION public._nf_receipt_no(p_manual_no text, p_narration text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'public'
AS $function$
  SELECT CASE WHEN p_manual_no ~ '^\d+(-[A-Z0-9]+)?$' THEN p_manual_no
              ELSE substring(p_narration FROM '(?:[Tt]oken|[Rr]eceipt) #(\d+)') END
$function$;
REVOKE ALL ON FUNCTION public._nf_receipt_no(text, text) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public._saf_money(p_company uuid, p_unit_code text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v_u jsonb; v_lines jsonb; v_drop text[]; v_drop_nos text[]; v_tokens text;
BEGIN
  SELECT e INTO v_u
    FROM jsonb_array_elements(public._nf_token_ledger_body(p_company, NULL, NULL)->'units') e
   WHERE e->>'unit_code' = p_unit_code LIMIT 1;
  IF v_u IS NULL THEN
    RETURN jsonb_build_object('token_numbers', NULL, 'receipts', '[]'::jsonb, 'total', 0);
  END IF;
  v_lines := COALESCE(v_u->'lines', '[]'::jsonb);

  -- 20261224g: parties paid and fully returned on this unit
  SELECT array_agg(p) INTO v_drop FROM (
    SELECT COALESCE(l->>'party', '') p
      FROM jsonb_array_elements(v_lines) l
     GROUP BY 1
    HAVING abs(sum((l->>'amount')::numeric)) < 1
       AND bool_or((l->>'amount')::numeric < 0)) x;
  v_drop := COALESCE(v_drop, ARRAY[]::text[]);

  SELECT array_agg(DISTINCT '#' || (l->>'voucher_no')) INTO v_drop_nos
    FROM jsonb_array_elements(v_lines) l
   WHERE COALESCE(l->>'party', '') = ANY (v_drop) AND NULLIF(l->>'voucher_no', '') IS NOT NULL;
  v_drop_nos := COALESCE(v_drop_nos, ARRAY[]::text[]);

  SELECT NULLIF(string_agg(t, ', ' ORDER BY ord), '') INTO v_tokens
    FROM unnest(string_to_array(COALESCE(v_u->>'tokens', ''), ', ')) WITH ORDINALITY AS s(t, ord)
   WHERE btrim(t) <> '' AND NOT (btrim(t) = ANY (v_drop_nos));

  RETURN jsonb_build_object(
    'token_numbers', v_tokens,
    'total',         COALESCE((v_u->>'net')::numeric, 0),
    'receipts', COALESCE((
       SELECT jsonb_agg(jsonb_build_object(
                'date',       l->>'date',
                'voucher_no', COALESCE(NULLIF(l->>'voucher_no', ''), l->>'system_no'),
                'system_no',  l->>'system_no',
                -- 20261231a: the receipt-book (token) number, for payments.manual_number
                'token_no',   (SELECT public._nf_receipt_no(v.manual_no, v.narration) FROM public.nf_vouchers v
                                WHERE v.company_id = p_company AND v.voucher_no = l->>'system_no' LIMIT 1),
                'party',      l->>'party',
                'mode', CASE
                          WHEN upper(COALESCE(l->>'system_no', l->>'voucher_no', '')) LIKE 'C%' THEN 'Cash'
                          WHEN upper(COALESCE(l->>'system_no', l->>'voucher_no', '')) LIKE 'B%' THEN 'Bank'
                          ELSE 'Journal' END,
                'amount',     (l->>'amount')::numeric)
              ORDER BY l->>'date', l->>'system_no')
         FROM jsonb_array_elements(v_lines) l
        WHERE NOT (COALESCE(l->>'party', '') = ANY (v_drop))), '[]'::jsonb));
END $function$;

CREATE OR REPLACE FUNCTION public._saf_make_sale(p_id uuid, p_by uuid, p_by_name text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE f public.sale_approval_forms; v_client uuid; v_code text; v_res jsonb; v_inst int;
        v_sale uuid; r jsonb; v_amt numeric; v_paid numeric := 0; v_n int := 0; v_pay jsonb;
        v_left numeric := 0;
BEGIN
  SELECT * INTO f FROM public.sale_approval_forms WHERE id = p_id FOR UPDATE;
  IF NOT FOUND THEN RETURN jsonb_build_object('success', false, 'error', 'not_found'); END IF;
  IF f.status <> 'approved' OR f.sale_id IS NOT NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'not_ready',
      'message', 'Only an approved form with no sale yet can be turned into a sale.'); END IF;

  SELECT id INTO v_client FROM public.clients
   WHERE company_id = f.company_id AND project_id = f.project_id
     AND regexp_replace(COALESCE(cnic, ''), '[^0-9]', '', 'g') = public._saf_digits(f.buyer_cnic) LIMIT 1;
  IF v_client IS NULL THEN
    v_code := public.generate_client_code(f.company_id, f.project_id);
    INSERT INTO public.clients (company_id, project_id, client_code, full_name, father_name, cnic, phone_primary,
                                address, country, status, overseas_local, next_of_kin_name, next_of_kin_relation,
                                next_of_kin_cnic, next_of_kin_phone, next_of_kin_address, client_photo_url, next_of_kin_photo_url, notes, created_by, current_address)
    VALUES (f.company_id, f.project_id, v_code, f.buyer_name, f.buyer_father, f.buyer_cnic, f.buyer_phone,
            f.buyer_address, 'Pakistan', 'active', 'local',
            f.nominee->>'name', f.nominee->>'relation', f.nominee->>'cnic', f.nominee->>'phone',
            NULLIF(btrim(f.nominee->>'address'), ''),
            f.buyer_photo_url, f.nominee_photo_url,
            'From ' || f.saf_no || ' (' || f.buyer_relation || ' ' || f.buyer_father || ')', p_by,
            NULLIF(btrim(f.buyer_current_address), ''))
    RETURNING id INTO v_client;
  ELSE
    UPDATE public.clients SET
      client_photo_url      = COALESCE(f.buyer_photo_url, client_photo_url),
      next_of_kin_photo_url = COALESCE(f.nominee_photo_url, next_of_kin_photo_url),
      next_of_kin_address   = COALESCE(NULLIF(btrim(f.nominee->>'address'), ''), next_of_kin_address),
      current_address       = COALESCE(NULLIF(btrim(f.buyer_current_address), ''), current_address),
      updated_at = now()
     WHERE id = v_client;
  END IF;

  SELECT count(*) INTO v_inst FROM jsonb_array_elements(f.schedule_json) e WHERE e->>'installment_type' = 'installment';
  v_res := public._create_sale_with_schedule_core(
    jsonb_build_object(
      'company_id', f.company_id, 'project_id', f.project_id, 'unit_id', f.unit_id, 'client_id', v_client,
      'agent_id', f.agent_id, 'price_per_sqft', f.rate_per_sqft, 'area_sqft', f.area_sqft,
      'discount', f.discount_amount, 'down_payment', f.dp_amount, 'installment_count', v_inst,
      'sale_date', f.sale_date, 'commission_rate', f.commission_pct, 'created_by', p_by,
      'notes', 'Sale Approval Form ' || f.saf_no || CASE WHEN f.approval_route = 'director' THEN ', approved by ' || f.approved_by_name
                 WHEN COALESCE(f.discount_amount, 0) > 0
                   THEN ', discount ' || to_char(f.discount_amount, 'FM999,999,999,990') || ' given, submitted by ' || COALESCE(f.submitted_by_name, '')
                 ELSE ', at the list price' END),
    f.schedule_json);
  IF NOT COALESCE((v_res->>'success')::boolean, false) THEN RETURN v_res; END IF;
  v_sale := (v_res->>'sale_id')::uuid;
  -- the nominee belongs to the sale, not only to the client: one buyer with two units names a nominee per unit
  -- (20261125a — GF-250 / GF-251 both showed the second form's nominee)
  UPDATE public.sales SET nominee_name = NULLIF(btrim(f.nominee->>'name'), ''),
         nominee_cnic = NULLIF(btrim(f.nominee->>'cnic'), ''), nominee_relation = NULLIF(btrim(f.nominee->>'relation'), '')
   WHERE id = v_sale AND f.nominee IS NOT NULL;

  -- payments = positive receipts capped at the NET received: a refund line
  -- (negative) cancels the token it refunds instead of being skipped
  SELECT COALESCE(sum(COALESCE((e->>'amount')::numeric, 0)), 0) INTO v_left
    FROM jsonb_array_elements(COALESCE(f.receipts, '[]'::jsonb)) e;
  FOR r IN SELECT e FROM jsonb_array_elements(COALESCE(f.receipts, '[]'::jsonb)) e ORDER BY e->>'date', e->>'system_no' LOOP
    v_amt := LEAST(COALESCE((r->>'amount')::numeric, 0), v_left);
    CONTINUE WHEN v_amt <= 0;
    v_pay := public._rms_insert_simple_payment(
      f.company_id, v_sale, v_client, f.project_id, v_amt,
      COALESCE(NULLIF(r->>'date', '')::date, f.sale_date),
      CASE r->>'mode' WHEN 'Cash' THEN 'cash' WHEN 'Bank' THEN 'bank_transfer' ELSE 'adjustment' END,
      COALESCE(NULLIF(r->>'voucher_no', ''), r->>'system_no'), NULL,
      'NexuFinance ' || COALESCE(NULLIF(r->>'system_no', ''), r->>'voucher_no', '') || ', received before the sale (' || f.saf_no || ')',
      p_by::text, NULL, NULL, NULLIF(r->>'token_no', ''));  -- 20261231a: the receipt (token) number
    IF NOT COALESCE((v_pay->>'success')::boolean, false) THEN
      RAISE EXCEPTION 'Could not record receipt %: %', r->>'voucher_no', v_pay; END IF;
    v_paid := v_paid + v_amt; v_n := v_n + 1;
    v_left := v_left - v_amt;
  END LOOP;

  IF f.reservation_id IS NOT NULL THEN
    UPDATE public.reservations SET status = 'converted', converted_sale_id = v_sale, updated_at = now()
     WHERE id = f.reservation_id AND status = 'active';
  END IF;
  UPDATE public.sale_approval_forms SET
    filed_by = COALESCE(filed_by, p_by), filed_by_name = COALESCE(filed_by_name, p_by_name),
    filed_at = COALESCE(filed_at, now()), updated_at = now()
   WHERE id = p_id;
  RETURN v_res || jsonb_build_object('saf_no', f.saf_no, 'payments', v_n, 'received', v_paid);
END $function$;

-- d. back-fill
DO $backfill$
DECLARE v_n int; v_named int;
BEGIN
  UPDATE public.payments p SET manual_number = x.no
    FROM (VALUES ('PAY-2612-0007', '330', 'NexuFinance CRV-0066 %Token #330 %'),
                 ('PAY-2611-0033', '138/140', 'NexuFinance JV-000003, received before the sale%'),
                 ('PAY-2611-0035', '138/140', 'NexuFinance JV-000003, received before the sale%')) AS x(code, no, note)
   WHERE p.company_id = '96d210e7-e63b-4ef0-b1d0-74e622eac7ce' AND p.payment_code = x.code
     AND p.manual_number IS NULL AND p.notes LIKE x.note;
  GET DIAGNOSTICS v_named = ROW_COUNT;
  IF v_named <> 3 THEN RAISE EXCEPTION '20261231a: expected 3 named payments, found %', v_named; END IF;

  UPDATE public.payments p SET manual_number = public._nf_receipt_no(v.manual_no, v.narration)
    FROM public.nf_vouchers v
   WHERE p.manual_number IS NULL
     AND p.notes ~ '^NexuFinance \S+, received before the sale \(SAF-\d+\)$'
     AND v.company_id = p.company_id
     AND v.voucher_no = substring(p.notes FROM '^NexuFinance (\S+), received before the sale')
     AND public._nf_receipt_no(v.manual_no, v.narration) IS NOT NULL;
  GET DIAGNOSTICS v_n = ROW_COUNT;
  RAISE NOTICE '20261231a: % payments given their receipt number', v_n + v_named;
END $backfill$;

-- e. refresh every plain draft once (trigger saf_draft_money does the work, as in 20261224g)
UPDATE public.sale_approval_forms SET updated_at = updated_at
 WHERE status = 'draft' AND transfers_sale_id IS NULL AND modifies_sale_id IS NULL;
