-- APPLIED 2026-12-17 as version 20261217090020 (Rashid: "yes").
-- 20261217a: the TRANSFER SAF - a re-sale of a sold unit goes through a Sale Approval Form (Rashid, 15-17 Dec 2026).
-- Naseer starts it from a running sale, writes the new buyer (CNIC, S/O, photos, nominee), the new rate and plan,
-- the transfer fee and any commission; Submit sends it to Rashid's Team & Approvals -> Approvals (no change to the
-- unit until then). Approve makes the transfer in one step: the old sale closes, the new buyer's sale is made from
-- the form, the old file's money is carried (20261215b), the fee becomes a receivable on the file that pays it, and
-- the form is filed with the new sale. Send back marks the form rejected; a new transfer form can then be started.
-- Decided by Rashid, 17-Dec-2026: commission on a transfer is 0 unless typed (then it needs a reason and shows as
-- its own line); a fee not yet received shows as due on the file; the old Transfer Unit screen is retired where
-- Sale Approval is on. Only companies with Sale Approval switched on see any of this.

ALTER TABLE public.sale_approval_forms
  ADD COLUMN IF NOT EXISTS transfers_sale_id uuid REFERENCES public.sales(id),
  ADD COLUMN IF NOT EXISTS transfer jsonb,
  ADD COLUMN IF NOT EXISTS approval_request_id uuid REFERENCES public.approval_requests(id);
COMMENT ON COLUMN public.sale_approval_forms.transfers_sale_id IS
  'A transfer form: the running sale it transfers to the buyer on this form (20261217a).';
COMMENT ON COLUMN public.sale_approval_forms.transfer IS
  'A transfer form: the old file as it stood (old_sale_no, old_client_name, old_price, old_received, old_unpaid) and the charges (fee, doc_charges, fee_paid_by, fee_received, fee_voucher, note).';

-- a file's money: its receipts (and shifts) and what it can carry, the same sum the carry itself uses
CREATE OR REPLACE FUNCTION public._saf_transfer_money(p_sale_id uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  SELECT jsonb_build_object(
    'receipts',
      COALESCE((SELECT jsonb_agg(jsonb_build_object('date', p.payment_date,
                  'voucher_no', COALESCE(p.voucher_code, p.payment_code) ||
                                CASE WHEN NULLIF(btrim(p.reference_no), '') IS NOT NULL THEN ' · ' || p.reference_no ELSE '' END,
                  'mode', CASE p.payment_method WHEN 'bank_transfer' THEN 'Bank' WHEN 'adjustment' THEN 'Adjust'
                               ELSE initcap(replace(p.payment_method, '_', ' ')) END,
                  'party', s.sale_number, 'amount', p.amount)
                  ORDER BY p.payment_date, p.created_at)
                  FROM public.payments p JOIN public.sales s ON s.id = p.sale_id
                 WHERE p.sale_id = p_sale_id AND p.status <> 'cancelled'), '[]'::jsonb)
      || COALESCE((SELECT jsonb_agg(jsonb_build_object('date', sh.shift_date, 'voucher_no', 'Shift',
                  'mode', CASE WHEN sh.to_sale_id = p_sale_id THEN 'Shifted in' ELSE 'Shifted out' END,
                  'party', sh.narration, 'amount', CASE WHEN sh.to_sale_id = p_sale_id THEN sh.amount ELSE -sh.amount END)
                  ORDER BY sh.shift_date)
                  FROM public.unit_amount_shifts sh
                 WHERE sh.to_sale_id = p_sale_id OR sh.from_sale_id = p_sale_id), '[]'::jsonb),
    'total', COALESCE((SELECT sum(amount) FROM public.payments WHERE sale_id = p_sale_id AND status <> 'cancelled'), 0)
           - COALESCE((SELECT sum(amount) FROM public.unit_amount_shifts WHERE from_sale_id = p_sale_id), 0)
           + COALESCE((SELECT sum(amount) FROM public.unit_amount_shifts WHERE to_sale_id = p_sale_id), 0));
$function$;
REVOKE ALL ON FUNCTION public._saf_transfer_money(uuid) FROM PUBLIC, anon, authenticated;

-- the units that can be transferred: every running sale
CREATE OR REPLACE FUNCTION public.saf_transfer_units()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE c jsonb := public._saf_me();
BEGIN
  IF c IS NULL THEN RETURN jsonb_build_object('success', false, 'error', 'no_session'); END IF;
  IF NOT (c->>'prepare')::boolean THEN RETURN jsonb_build_object('success', false, 'error', 'forbidden'); END IF;
  RETURN jsonb_build_object('success', true, 'rows', COALESCE((
    SELECT jsonb_agg(jsonb_build_object('sale_id', s.id, 'sale_number', s.sale_number,
             'unit_code', COALESCE(NULLIF(u.unit_code, ''), u.unit_no), 'floor_label', u.floor_label,
             'client', btrim(cl.full_name), 'agent', a.full_name,
             'received', (public._saf_transfer_money(s.id)->>'total')::numeric,
             'open_form', (SELECT f.saf_no FROM public.sale_approval_forms f
                            WHERE f.unit_id = u.id AND f.status IN ('draft','submitted','verified') LIMIT 1))
           ORDER BY u.floor_label, u.unit_no)
      FROM public.sales s JOIN public.units u ON u.id = s.unit_id
      LEFT JOIN public.clients cl ON cl.id = s.client_id
      LEFT JOIN public.agents a ON a.id = s.agent_id
     WHERE s.company_id = (c->>'company_id')::uuid AND s.status = 'active'), '[]'::jsonb));
END $function$;
REVOKE ALL ON FUNCTION public.saf_transfer_units() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.saf_transfer_units() TO authenticated;

-- start a transfer form from a running sale
CREATE OR REPLACE FUNCTION public.saf_transfer_start(p_sale_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE c jsonb := public._saf_me(); v_s public.sales; v_u public.units; v_open public.sale_approval_forms;
        v_no int; v_id uuid; v_blk jsonb; v_m jsonb; v_f jsonb; v_tr jsonb;
BEGIN
  IF c IS NULL THEN RETURN jsonb_build_object('success', false, 'error', 'no_session'); END IF;
  IF NOT (c->>'prepare')::boolean THEN
    RETURN jsonb_build_object('success', false, 'error', 'forbidden', 'message', 'Only Accounts prepares a transfer form.'); END IF;
  SELECT * INTO v_s FROM public.sales WHERE id = p_sale_id AND company_id = (c->>'company_id')::uuid AND status = 'active';
  IF NOT FOUND THEN RETURN jsonb_build_object('success', false, 'error', 'not_found', 'message', 'That sale is not running.'); END IF;
  SELECT * INTO v_u FROM public.units WHERE id = v_s.unit_id FOR UPDATE;
  IF NOT public._saf_on(v_u.company_id) THEN
    RETURN jsonb_build_object('success', false, 'error', 'not_enabled', 'message', 'Sale Approval Forms are not switched on for this company.'); END IF;

  SELECT * INTO v_open FROM public.sale_approval_forms
   WHERE unit_id = v_u.id AND status IN ('draft','submitted','verified') ORDER BY created_at DESC LIMIT 1;
  IF FOUND THEN
    IF v_open.transfers_sale_id = v_s.id THEN
      RETURN jsonb_build_object('success', true, 'existing', true, 'saf', public._saf_view(v_open.id)); END IF;
    RETURN jsonb_build_object('success', false, 'error', 'open_form_exists',
      'message', COALESCE(NULLIF(v_u.unit_code, ''), v_u.unit_no) || ' already has ' || v_open.saf_no || ' in progress.'); END IF;

  v_blk := public._saf_unit_block(v_u.id);
  v_m   := public._saf_transfer_money(v_s.id);
  INSERT INTO public.saf_counters (company_id, last_no) VALUES (v_u.company_id, 1)
  ON CONFLICT (company_id) DO UPDATE SET last_no = public.saf_counters.last_no + 1
  RETURNING last_no INTO v_no;
  -- the unit's list rate to start from; no discount; commission 0 unless written (Rashid, 17-Dec-2026)
  v_f := public._saf_compute(v_blk || jsonb_build_object(
           'plan_type', 'standard', 'sale_date', CURRENT_DATE, 'total_received', v_m->'total',
           'discount_amount', 0, 'commission_standard_pct', 0, 'commission_pct', 0));
  v_tr := jsonb_build_object(
    'old_sale_id', v_s.id, 'old_sale_no', v_s.sale_number, 'old_client_id', v_s.client_id,
    'old_client_name', (SELECT btrim(full_name) FROM public.clients WHERE id = v_s.client_id),
    'old_price', v_s.net_amount, 'old_received', v_m->'total',
    'old_agent_name', (SELECT full_name FROM public.agents WHERE id = v_s.agent_id),
    'old_unpaid', (SELECT count(*) FROM public.installments WHERE sale_id = v_s.id AND status IN ('pending','partial','overdue')),
    'fee', 0, 'doc_charges', 0, 'fee_paid_by', 'new', 'fee_received', false, 'fee_voucher', NULL, 'note', NULL);

  INSERT INTO public.sale_approval_forms (
    company_id, project_id, unit_id, saf_no, status, transfers_sale_id, transfer,
    unit_code, floor_label, block, area_sqft, rate_per_sqft, base_price,
    plan_type, standard_discount_pct, discount_amount, discount_pct, net_price, dp_pct, dp_amount,
    installment_count, installment_amount, first_due_date, schedule_json, sale_date,
    receipts, total_received, dp_balance, money_as_of,
    agent_id, agent_name, commission_standard_pct, commission_pct, commission_amount,
    prepared_by, prepared_by_name, prepared_at)
  VALUES (
    v_u.company_id, v_u.project_id, v_u.id, 'SAF-' || lpad(v_no::text, 4, '0'), 'draft', v_s.id, v_tr,
    v_blk->>'unit_code', v_blk->>'floor_label', v_blk->>'block', (v_blk->>'area_sqft')::numeric,
    (v_blk->>'rate_per_sqft')::numeric, (v_blk->>'base_price')::numeric,
    v_f->>'plan_type', (v_f->>'standard_discount_pct')::numeric, (v_f->>'discount_amount')::numeric,
    (v_f->>'discount_pct')::numeric, (v_f->>'net_price')::numeric, (v_f->>'dp_pct')::numeric, (v_f->>'dp_amount')::numeric,
    (v_f->>'installment_count')::int, (v_f->>'installment_amount')::numeric, (v_f->>'first_due_date')::date,
    v_f->'schedule_json', (v_f->>'sale_date')::date,
    v_m->'receipts', (v_m->>'total')::numeric, (v_f->>'dp_balance')::numeric, now(),
    v_s.agent_id, (SELECT a.full_name FROM public.agents a WHERE a.id = v_s.agent_id), 0, 0, 0,
    (c->>'user_id')::uuid, c->>'name', now())
  RETURNING id INTO v_id;
  RETURN jsonb_build_object('success', true, 'saf', public._saf_view(v_id));
END $function$;
REVOKE ALL ON FUNCTION public.saf_transfer_start(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.saf_transfer_start(uuid) TO authenticated;

-- submit a transfer form: it goes to the approver; nothing on the unit changes
CREATE OR REPLACE FUNCTION public._saf_transfer_submit(p_id uuid, c jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v_row public.sale_approval_forms; v_s public.sales; v_m jsonb; v_f jsonb; v_p jsonb; v_tr jsonb;
        v_ar jsonb; v_now timestamptz := now(); v_recv numeric; v_dp numeric;
BEGIN
  SELECT * INTO v_row FROM public.sale_approval_forms WHERE id = p_id FOR UPDATE;
  SELECT * INTO v_s FROM public.sales WHERE id = v_row.transfers_sale_id AND status = 'active' AND unit_id = v_row.unit_id;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('success', false, 'error', 'sale_moved',
      'message', 'The sale this form transfers is no longer running on ' || v_row.unit_code || '. Discard this form.'); END IF;
  v_m := public._saf_transfer_money(v_s.id);
  v_f := public._saf_compute(to_jsonb(v_row) || jsonb_build_object('total_received', v_m->'total'));
  v_p := public._saf_problems(v_f);
  IF jsonb_array_length(v_p) > 0 THEN
    RETURN jsonb_build_object('success', false, 'error', 'incomplete', 'problems', v_p,
      'message', 'This form cannot be submitted yet: ' || (v_p->>0)); END IF;
  v_recv := (v_m->>'total')::numeric; v_dp := (v_f->>'dp_amount')::numeric;
  v_tr := COALESCE(v_row.transfer, '{}'::jsonb) || jsonb_build_object('old_price', v_s.net_amount, 'old_received', v_recv,
    'old_unpaid', (SELECT count(*) FROM public.installments WHERE sale_id = v_s.id AND status IN ('pending','partial','overdue')));

  UPDATE public.sale_approval_forms SET
    status = 'submitted', approval_route = 'director',
    net_price = (v_f->>'net_price')::numeric, dp_amount = v_dp,
    discount_amount = (v_f->>'discount_amount')::numeric, discount_pct = (v_f->>'discount_pct')::numeric,
    discount_beyond_standard = (v_f->>'discount_beyond_standard')::boolean,
    installment_amount = (v_f->>'installment_amount')::numeric, schedule_json = v_f->'schedule_json',
    commission_amount = (v_f->>'commission_amount')::numeric,
    receipts = v_m->'receipts', total_received = v_recv, dp_balance = (v_f->>'dp_balance')::numeric, money_as_of = v_now,
    transfer = v_tr,
    buyer_cnic = regexp_replace(public._saf_digits(buyer_cnic), '^(\d{5})(\d{7})(\d)$', '\1-\2-\3'),
    submitted_by = (c->>'user_id')::uuid, submitted_by_name = c->>'name', submitted_at = v_now,
    accounts_verified_by = (c->>'user_id')::uuid, accounts_verified_by_name = c->>'name', accounts_verified_at = v_now,
    updated_at = v_now
  WHERE id = p_id;

  v_ar := public.create_approval_request(jsonb_build_object(
    'request_type', 'transfer', 'entity_table', 'units', 'entity_id', v_row.unit_id, 'project_id', v_row.project_id,
    'title', 'Unit transfer · ' || v_row.unit_code || ' · ' || COALESCE(v_tr->>'old_client_name', '') || ' → ' || btrim(v_row.buyer_name),
    'description', 'Transfer form ' || v_row.saf_no,
    'comment', COALESCE(NULLIF(btrim(v_tr->>'note'), ''), 'Transfer form ' || v_row.saf_no || ' submitted'),
    'amount', (v_f->>'net_price')::numeric,
    'payload', jsonb_build_object(
      'saf_id', p_id, 'saf_no', v_row.saf_no, 'unit_id', v_row.unit_id, 'unit_code', v_row.unit_code, 'project_id', v_row.project_id,
      'transfer_date', (v_f->>'sale_date')::date,
      'old_sale_id', v_s.id, 'old_sale_no', v_s.sale_number, 'old_client_id', v_s.client_id, 'old_client_name', v_tr->>'old_client_name',
      'old_sale_price', v_s.net_amount, 'carried', v_recv,
      'new_client_name', btrim(v_row.buyer_name), 'new_client_cnic_ok', length(public._saf_digits(v_row.buyer_cnic)) = 13,
      'new_client_photo', v_row.buyer_photo_url IS NOT NULL, 'nominee_name', NULLIF(btrim(v_row.nominee->>'name'), ''),
      'rate', v_row.rate_per_sqft, 'area', v_row.area_sqft, 'discount', (v_f->>'discount_amount')::numeric,
      'new_price', (v_f->>'net_price')::numeric, 'dp', v_dp, 'dp_due', GREATEST(v_dp - v_recv, 0),
      'plan', v_f->>'plan_type', 'installment_count', (v_f->>'installment_count')::int,
      'installment_amount', (v_f->>'installment_amount')::numeric, 'first_due_date', v_f->>'first_due_date',
      'transfer_fee', COALESCE((v_tr->>'fee')::numeric, 0), 'documentation_charges', COALESCE((v_tr->>'doc_charges')::numeric, 0),
      'charges_paid_by', COALESCE(v_tr->>'fee_paid_by', 'new'), 'fee_received', COALESCE((v_tr->>'fee_received')::boolean, false),
      'fee_voucher', v_tr->>'fee_voucher',
      'agent_name', v_row.agent_name, 'commission_pct', COALESCE((v_f->>'commission_pct')::numeric, 0),
      'commission_amount', COALESCE((v_f->>'commission_amount')::numeric, 0), 'commission_reason', v_row.commission_reason,
      'notes', NULLIF(btrim(v_tr->>'note'), ''))));
  IF NOT COALESCE((v_ar->>'success')::boolean, false) THEN
    RAISE EXCEPTION 'The approval request could not be made: %', COALESCE(v_ar->>'message', v_ar->>'error'); END IF;
  UPDATE public.sale_approval_forms SET approval_request_id = (v_ar->>'id')::uuid WHERE id = p_id;
  RETURN jsonb_build_object('success', true, 'request_id', v_ar->>'id', 'saf', public._saf_view(p_id));
END $function$;
REVOKE ALL ON FUNCTION public._saf_transfer_submit(uuid, jsonb) FROM PUBLIC, anon, authenticated;

-- approve a transfer form: the transfer, from the form, in one step
CREATE OR REPLACE FUNCTION public._saf_transfer_apply(p_saf uuid, p_by uuid, p_by_name text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE f public.sale_approval_forms; v_s public.sales; v_client uuid; v_code text; v_res jsonb; v_inst jsonb; v_n int;
        v_sale uuid; v_tr jsonb; v_fee numeric; v_paid boolean; v_new jsonb; v_snap jsonb; v_now timestamptz := now();
BEGIN
  SELECT * INTO f FROM public.sale_approval_forms WHERE id = p_saf FOR UPDATE;
  IF NOT FOUND OR f.transfers_sale_id IS NULL THEN RETURN jsonb_build_object('success', false, 'error', 'not_found'); END IF;
  IF f.status NOT IN ('submitted','verified') THEN
    RETURN jsonb_build_object('success', false, 'error', 'not_submitted', 'message', f.saf_no || ' is ' || f.status || '.'); END IF;
  SELECT * INTO v_s FROM public.sales WHERE id = f.transfers_sale_id AND status = 'active' AND unit_id = f.unit_id;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('success', false, 'error', 'sale_moved',
      'message', 'The sale on ' || f.unit_code || ' changed after the form was submitted. Send it back.'); END IF;
  v_tr := COALESCE(f.transfer, '{}'::jsonb);

  -- the buyer, by the rule a new sale form uses: the CNIC finds the client in the project, or a new client is made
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
            'From transfer form ' || f.saf_no || ' (' || f.buyer_relation || ' ' || f.buyer_father || ')', p_by,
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
  IF v_client = v_s.client_id THEN
    RETURN jsonb_build_object('success', false, 'error', 'same_client',
      'message', 'The new buyer has the same CNIC as the owner now. A transfer is to someone else.'); END IF;

  v_inst := COALESCE((SELECT jsonb_agg(e ORDER BY (e->>'installment_number')::int) FROM jsonb_array_elements(f.schedule_json) e
                       WHERE e->>'installment_type' <> 'down_payment'), '[]'::jsonb);
  SELECT count(*) INTO v_n FROM jsonb_array_elements(f.schedule_json) e WHERE e->>'installment_type' = 'installment';
  v_res := public._execute_unit_transfer_v2_core(
    p_company_id => f.company_id, p_transfer_date => f.sale_date, p_unit_id => f.unit_id, p_project_id => f.project_id,
    p_old_sale_id => v_s.id, p_old_client_id => v_s.client_id,
    p_old_total_paid => COALESCE(f.total_received, 0),
    p_old_outstanding => GREATEST(COALESCE(v_s.net_amount, 0) - COALESCE(f.total_received, 0), 0),
    p_old_sale_price => v_s.net_amount,
    p_old_close_note => 'Transfer form ' || f.saf_no || ' to ' || btrim(f.buyer_name),
    p_new_client_id => v_client,
    p_new_sale => jsonb_build_object('price_per_sqft', f.rate_per_sqft, 'area_sqft', f.area_sqft, 'discount', f.discount_amount,
                    'down_payment', f.dp_amount, 'installment_count', v_n,
                    'payment_plan_type', CASE f.plan_type WHEN 'full_100' THEN 'full_cash' WHEN 'custom' THEN 'custom' ELSE 'installment' END,
                    'notes', 'Transfer form ' || f.saf_no || ', from ' || v_s.sale_number),
    p_installments => v_inst,
    p_transfer_fee => COALESCE((v_tr->>'fee')::numeric, 0), p_documentation_charges => COALESCE((v_tr->>'doc_charges')::numeric, 0),
    p_charges_paid_by => COALESCE(v_tr->>'fee_paid_by', 'new'), p_charges_reference => NULLIF(btrim(v_tr->>'fee_voucher'), ''),
    p_agent_id => f.agent_id, p_commission_rate => COALESCE(f.commission_pct, 0),
    p_notes => NULLIF(btrim(v_tr->>'note'), ''), p_created_by => p_by::text);
  IF NOT COALESCE((v_res->>'success')::boolean, false) THEN RETURN v_res; END IF;
  v_sale := (v_res->>'new_sale_id')::uuid;

  UPDATE public.sales SET saf_id = f.id,
         nominee_name = NULLIF(btrim(f.nominee->>'name'), ''), nominee_cnic = NULLIF(btrim(f.nominee->>'cnic'), ''),
         nominee_relation = NULLIF(btrim(f.nominee->>'relation'), '')
   WHERE id = v_sale;

  -- the fee: due on the file that pays it, or recorded as received with its voucher
  v_fee := COALESCE((v_tr->>'fee')::numeric, 0) + COALESCE((v_tr->>'doc_charges')::numeric, 0);
  v_paid := COALESCE((v_tr->>'fee_received')::boolean, false);
  IF v_fee > 0 THEN
    INSERT INTO public.additional_receivables (company_id, project_id, sale_id, unit_id, client_id, amount, description,
                                               due_date, status, paid_amount, paid_date, notes, created_by)
    VALUES (f.company_id, f.project_id,
            CASE WHEN v_tr->>'fee_paid_by' = 'old' THEN v_s.id ELSE v_sale END, f.unit_id,
            CASE WHEN v_tr->>'fee_paid_by' = 'old' THEN v_s.client_id ELSE v_client END,
            v_fee, 'Transfer fee ' || (v_res->>'voucher_no') || ' (' || f.saf_no || ')', f.sale_date,
            CASE WHEN v_paid THEN 'paid' ELSE 'pending' END, CASE WHEN v_paid THEN v_fee END, CASE WHEN v_paid THEN f.sale_date END,
            CASE WHEN v_paid THEN 'Received, NexuFinance ' || COALESCE(v_tr->>'fee_voucher', '') END, p_by);
  END IF;

  -- the form: approved, with the sale it made, and its fingerprint
  v_new := to_jsonb(f) || jsonb_build_object('status', 'approved', 'approved_by', p_by, 'approved_by_name', p_by_name,
             'approved_at', v_now, 'transfer', v_tr || jsonb_build_object('voucher_no', v_res->>'voucher_no',
               'carried', v_res->'carried', 'new_sale_no', v_res->>'new_sale_number'));
  v_snap := v_new - ARRAY['snapshot','snapshot_hash','pdf_sha256','pdf_path','sale_id','superseded_by','updated_at','status',
                          'filed_by','filed_by_name','filed_at'];
  UPDATE public.sale_approval_forms SET
    status = 'approved', approved_by = p_by, approved_by_name = p_by_name, approved_at = v_now,
    transfer = v_new->'transfer', sale_id = v_sale,
    snapshot = v_snap, snapshot_hash = encode(sha256(convert_to(v_snap::text, 'UTF8')), 'hex'),
    filed_by = p_by, filed_by_name = p_by_name, filed_at = v_now, updated_at = v_now
  WHERE id = f.id;
  RETURN v_res || jsonb_build_object('saf_no', f.saf_no, 'client_id', v_client);
END $function$;
REVOKE ALL ON FUNCTION public._saf_transfer_apply(uuid, uuid, text) FROM PUBLIC, anon, authenticated;


-- the inputs a form takes: a transfer form also its own rate and its charges (saf_save drops them on other forms)
CREATE OR REPLACE FUNCTION public._saf_inputs(p jsonb)
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
AS $function$
  SELECT COALESCE(jsonb_object_agg(k, v), '{}'::jsonb) FROM jsonb_each(COALESCE(p, '{}'::jsonb)) AS e(k, v)
   WHERE k = ANY (ARRAY['plan_type','discount_amount','discount_reason','discount_approved_by',
                        'installment_count','first_due_date','balloon_amount','balloon_due_date',
                        'schedule_json','sale_date',
                        'buyer_name','buyer_relation','buyer_father','buyer_cnic','buyer_phone','buyer_address','buyer_current_address',
                        'buyer_name_reason','nominee','buyer_photo_url','nominee_photo_url',
                        'agent_id','sub_agent_name','commission_pct','commission_reason',
                        'rate_per_sqft','transfer']);
$function$;

-- what stops a submit: on a transfer, an agent only when there is a commission; the new rate; a received fee's voucher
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
  IF NULLIF(f->>'agent_id', '') IS NULL
     AND (NULLIF(f->>'transfers_sale_id', '') IS NULL OR COALESCE((f->>'commission_pct')::numeric, 0) > 0) THEN
    p := p || '"Pick the agent who sold it."'; END IF;
  IF NULLIF(f->>'transfers_sale_id', '') IS NOT NULL THEN   -- 20261217a: a transfer form
    IF COALESCE((f->>'rate_per_sqft')::numeric, 0) <= 0 THEN p := p || '"Write the new rate per sqft."'; END IF;
    IF COALESCE((f#>>'{transfer,fee}')::numeric, 0) < 0 OR COALESCE((f#>>'{transfer,doc_charges}')::numeric, 0) < 0 THEN
      p := p || '"The transfer charges cannot be below zero."'; END IF;
    IF COALESCE((f#>>'{transfer,fee_received}')::boolean, false) AND NULLIF(btrim(f#>>'{transfer,fee_voucher}'), '') IS NULL THEN
      p := p || '"The fee is marked received: write its NexuFinance voucher."'; END IF;
  END IF;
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

-- saving a draft: a transfer form keeps its own rate (base = area x rate), its charges, its discount when the plan
-- changes, and its commission (0 unless written) when the agent changes
CREATE OR REPLACE FUNCTION public.saf_save(p_id uuid, p_input jsonb, p_commit boolean DEFAULT true)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE c jsonb := public._saf_me(); v_row public.sale_approval_forms;
        v_in jsonb := public._saf_inputs(p_input); v_f jsonb; v_agent uuid; v_dir uuid; v_dir_name text;
        c_deal constant text[] := ARRAY['plan_type','standard_discount_pct','discount_amount','discount_pct','discount_reason',
                                        'discount_approved_by','discount_beyond_standard','net_price','dp_pct','dp_amount',
                                        'installment_count','installment_amount','first_due_date','balloon_amount',
                                        'balloon_due_date','schedule_json','sale_date','dp_balance'];
BEGIN
  IF c IS NULL THEN RETURN jsonb_build_object('success', false, 'error', 'no_session'); END IF;
  IF NOT (c->>'prepare')::boolean THEN RETURN jsonb_build_object('success', false, 'error', 'forbidden'); END IF;
  SELECT * INTO v_row FROM public.sale_approval_forms
   WHERE id = p_id AND company_id = (c->>'company_id')::uuid FOR UPDATE;
  IF NOT FOUND THEN RETURN jsonb_build_object('success', false, 'error', 'not_found'); END IF;
  IF v_row.status <> 'draft' THEN
    RETURN jsonb_build_object('success', false, 'error', 'not_draft',
      'message', 'Only a draft can be changed. This form is ' || v_row.status || '.'); END IF;
  -- 20261130d: a modification of a made sale changes the people on it, never the deal
  IF v_row.modifies_sale_id IS NOT NULL THEN v_in := v_in - c_deal; END IF;
  -- 20261217a: only a transfer form has its own rate and charges
  IF v_row.transfers_sale_id IS NULL THEN v_in := v_in - 'rate_per_sqft' - 'transfer';
  ELSE
    v_in := v_in || jsonb_build_object('transfer', COALESCE(v_row.transfer, '{}'::jsonb) ||
      COALESCE((SELECT jsonb_object_agg(k, v) FROM jsonb_each(CASE WHEN jsonb_typeof(v_in->'transfer') = 'object' THEN v_in->'transfer' ELSE '{}'::jsonb END) e(k, v)
                 WHERE k = ANY (ARRAY['fee','doc_charges','fee_paid_by','fee_received','fee_voucher','note'])), '{}'::jsonb));
  END IF;

  v_agent := COALESCE(NULLIF(v_in->>'agent_id', '')::uuid, v_row.agent_id);
  IF v_agent IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.agents a WHERE a.id = v_agent
        AND a.company_id = v_row.company_id AND a.project_id = v_row.project_id) THEN
    RETURN jsonb_build_object('success', false, 'error', 'bad_agent', 'message', 'That agent is not on this project.'); END IF;
  v_dir := COALESCE(NULLIF(v_in->>'discount_approved_by', '')::uuid, v_row.discount_approved_by);
  IF v_dir IS NOT NULL THEN
    SELECT su.full_name INTO v_dir_name FROM public.sales_users su
     WHERE su.id = v_dir AND su.company_id = v_row.company_id AND su.role = 'director';
    IF v_dir_name IS NULL AND v_row.modifies_sale_id IS NOT NULL THEN v_dir_name := v_row.discount_approved_by_name; END IF;
    IF v_dir_name IS NULL THEN
      RETURN jsonb_build_object('success', false, 'error', 'bad_director', 'message', 'Discount approved by must be a director.'); END IF;
  END IF;

  v_f := to_jsonb(v_row) || v_in;
  IF v_row.transfers_sale_id IS NOT NULL THEN
    v_f := v_f || jsonb_build_object('rate_per_sqft', GREATEST(COALESCE(NULLIF(v_f->>'rate_per_sqft', '')::numeric, 0), 0),
                                     'base_price', round(COALESCE(v_row.area_sqft, 0) * GREATEST(COALESCE(NULLIF(v_f->>'rate_per_sqft', '')::numeric, 0), 0), 0));
  END IF;
  IF v_agent IS DISTINCT FROM v_row.agent_id AND v_row.transfers_sale_id IS NULL THEN
    v_f := v_f || jsonb_build_object('commission_standard_pct', public._saf_std_commission(v_row.company_id, v_row.project_id, v_agent));
    IF NOT (v_in ? 'commission_pct') THEN v_f := v_f - 'commission_pct'; END IF;
  END IF;
  IF (v_f->>'plan_type') IS DISTINCT FROM v_row.plan_type AND NOT (v_in ? 'discount_amount') AND v_row.transfers_sale_id IS NULL THEN
    v_f := v_f - 'discount_amount';
  END IF;
  v_f := public._saf_compute(v_f);
  IF v_row.modifies_sale_id IS NOT NULL THEN
    -- the deal exactly as the sale has it; the commission on that net price
    v_f := v_f || (SELECT jsonb_object_agg(k, to_jsonb(v_row)->k) FROM unnest(c_deal) k)
               || jsonb_build_object('commission_amount', round(v_row.net_price * COALESCE((v_f->>'commission_pct')::numeric, 0) / 100, 0),
                                     'schedule_total', (SELECT COALESCE(sum((e->>'amount_due')::numeric), 0) FROM jsonb_array_elements(v_row.schedule_json) e));
  END IF;

  IF NOT COALESCE(p_commit, true) THEN
    RETURN jsonb_build_object('success', true, 'preview', true,
      'saf', v_f || jsonb_build_object('flags', public._saf_flags(v_f), 'problems', public._saf_problems(v_f)));
  END IF;

  UPDATE public.sale_approval_forms SET
    plan_type = v_f->>'plan_type', standard_discount_pct = (v_f->>'standard_discount_pct')::numeric,
    discount_amount = (v_f->>'discount_amount')::numeric, discount_pct = (v_f->>'discount_pct')::numeric,
    discount_reason = NULLIF(btrim(v_f->>'discount_reason'), ''),
    discount_approved_by = v_dir, discount_approved_by_name = v_dir_name,
    discount_beyond_standard = (v_f->>'discount_beyond_standard')::boolean,
    net_price = (v_f->>'net_price')::numeric, dp_pct = (v_f->>'dp_pct')::numeric, dp_amount = (v_f->>'dp_amount')::numeric,
    installment_count = (v_f->>'installment_count')::int, installment_amount = (v_f->>'installment_amount')::numeric,
    first_due_date = (v_f->>'first_due_date')::date,
    balloon_amount = (v_f->>'balloon_amount')::numeric, balloon_due_date = (v_f->>'balloon_due_date')::date,
    schedule_json = v_f->'schedule_json', sale_date = (v_f->>'sale_date')::date,
    buyer_name = NULLIF(btrim(v_f->>'buyer_name'), ''), buyer_relation = NULLIF(v_f->>'buyer_relation', ''),
    buyer_father = NULLIF(btrim(v_f->>'buyer_father'), ''), buyer_cnic = NULLIF(btrim(v_f->>'buyer_cnic'), ''),
    buyer_phone = NULLIF(btrim(v_f->>'buyer_phone'), ''), buyer_address = NULLIF(btrim(v_f->>'buyer_address'), ''),
    buyer_current_address = NULLIF(btrim(v_f->>'buyer_current_address'), ''),
    buyer_name_reason = NULLIF(btrim(v_f->>'buyer_name_reason'), ''),
    co_buyer = CASE WHEN jsonb_typeof(v_f->'co_buyer') = 'object' THEN v_f->'co_buyer' END,
    nominee  = CASE WHEN jsonb_typeof(v_f->'nominee')  = 'object' THEN v_f->'nominee'  END,
    buyer_photo_url   = public._saf_photo_ok(v_row.company_id, v_f->>'buyer_photo_url'),
    nominee_photo_url = public._saf_photo_ok(v_row.company_id, v_f->>'nominee_photo_url'),
    dp_balance = (v_f->>'dp_balance')::numeric,
    agent_id = v_agent, agent_name = (SELECT a.full_name FROM public.agents a WHERE a.id = v_agent),
    sub_agent_name = NULLIF(btrim(v_f->>'sub_agent_name'), ''),
    commission_standard_pct = (v_f->>'commission_standard_pct')::numeric,
    commission_pct = (v_f->>'commission_pct')::numeric, commission_amount = (v_f->>'commission_amount')::numeric,
    commission_reason = NULLIF(btrim(v_f->>'commission_reason'), ''),
    rate_per_sqft = CASE WHEN v_row.transfers_sale_id IS NOT NULL THEN (v_f->>'rate_per_sqft')::numeric ELSE rate_per_sqft END,
    base_price    = CASE WHEN v_row.transfers_sale_id IS NOT NULL THEN (v_f->>'base_price')::numeric ELSE base_price END,
    transfer      = CASE WHEN v_row.transfers_sale_id IS NOT NULL THEN v_f->'transfer' ELSE transfer END,
    updated_at = now()
  WHERE id = p_id;
  RETURN jsonb_build_object('success', true, 'saf', public._saf_view(p_id));
END $function$;

-- submit: a transfer form goes to the approver; every other form as before
CREATE OR REPLACE FUNCTION public.saf_submit(p_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE c jsonb := public._saf_me(); v_row public.sale_approval_forms; v_blk jsonb; v_m jsonb; v_f jsonb; v_p jsonb;
        v_full boolean; v_now timestamptz := now(); v_snap jsonb; v_sale jsonb;
BEGIN
  IF c IS NULL THEN RETURN jsonb_build_object('success', false, 'error', 'no_session'); END IF;
  IF NOT (c->>'prepare')::boolean THEN RETURN jsonb_build_object('success', false, 'error', 'forbidden'); END IF;
  SELECT * INTO v_row FROM public.sale_approval_forms
   WHERE id = p_id AND company_id = (c->>'company_id')::uuid FOR UPDATE;
  IF NOT FOUND THEN RETURN jsonb_build_object('success', false, 'error', 'not_found'); END IF;
  IF v_row.status <> 'draft' THEN RETURN jsonb_build_object('success', false, 'error', 'not_draft'); END IF;
  IF v_row.transfers_sale_id IS NOT NULL THEN RETURN public._saf_transfer_submit(p_id, c); END IF;   -- 20261217a
  IF EXISTS (SELECT 1 FROM public.sales s WHERE s.unit_id = v_row.unit_id AND s.status = 'active') THEN
    RETURN jsonb_build_object('success', false, 'error', 'already_sold', 'message', 'This unit already has an active sale.'); END IF;

  v_blk := public._saf_unit_block(v_row.unit_id);
  v_m   := public._saf_money(v_row.company_id, v_blk->>'unit_code');
  v_f := public._saf_compute(to_jsonb(v_row) || v_blk || jsonb_build_object('total_received', v_m->'total'));
  v_p := public._saf_problems(v_f);
  IF jsonb_array_length(v_p) > 0 THEN
    RETURN jsonb_build_object('success', false, 'error', 'incomplete', 'problems', v_p,
      'message', 'This form cannot be submitted yet: ' || (v_p->>0)); END IF;
  v_full := COALESCE((v_f->>'discount_amount')::numeric, 0) <= 0
        AND COALESCE((v_f->>'net_price')::numeric, 0) >= COALESCE((v_blk->>'base_price')::numeric, 0);

  UPDATE public.sale_approval_forms SET
    status = 'submitted', approval_route = 'plan',  -- 20261017a: no director step any more
    unit_code = v_blk->>'unit_code', floor_label = v_blk->>'floor_label', block = v_blk->>'block',
    area_sqft = (v_blk->>'area_sqft')::numeric, rate_per_sqft = (v_blk->>'rate_per_sqft')::numeric,
    base_price = (v_blk->>'base_price')::numeric,
    net_price = (v_f->>'net_price')::numeric, dp_amount = (v_f->>'dp_amount')::numeric,
    discount_amount = (v_f->>'discount_amount')::numeric, discount_pct = (v_f->>'discount_pct')::numeric,
    discount_beyond_standard = (v_f->>'discount_beyond_standard')::boolean,
    installment_amount = (v_f->>'installment_amount')::numeric, schedule_json = v_f->'schedule_json',
    commission_amount = (v_f->>'commission_amount')::numeric,
    token_numbers = v_m->>'token_numbers', receipts = v_m->'receipts', total_received = (v_m->>'total')::numeric,
    dp_balance = (v_f->>'dp_balance')::numeric, money_as_of = v_now,
    buyer_cnic = regexp_replace(public._saf_digits(buyer_cnic), '^(\d{5})(\d{7})(\d)$', '\1-\2-\3'),
    submitted_by = (c->>'user_id')::uuid, submitted_by_name = c->>'name', submitted_at = v_now,
    accounts_verified_by = (c->>'user_id')::uuid, accounts_verified_by_name = c->>'name', accounts_verified_at = v_now,
    updated_at = v_now
  WHERE id = p_id;

  IF true THEN  -- 20261017a: every form, discount or not, makes the sale on submit
    SELECT * INTO v_row FROM public.sale_approval_forms WHERE id = p_id;
    IF v_row.supersedes_id IS NOT NULL THEN
      UPDATE public.sale_approval_forms SET status = 'superseded', superseded_by = v_row.id, updated_at = v_now
       WHERE id = v_row.supersedes_id AND status IN ('approved','rejected') AND sale_id IS NULL;
    END IF;
    v_snap := (to_jsonb(v_row) || jsonb_build_object('approved_at', v_now))
              - ARRAY['snapshot','snapshot_hash','pdf_sha256','pdf_path','sale_id','superseded_by','updated_at','status',
                      'filed_by','filed_by_name','filed_at'];
    UPDATE public.sale_approval_forms SET status = 'approved', approved_at = v_now, updated_at = v_now,
      snapshot = v_snap, snapshot_hash = encode(sha256(convert_to(v_snap::text, 'UTF8')), 'hex')
    WHERE id = p_id;
    -- 20261014b: no director needed, so the sale is made now
    v_sale := public._saf_make_sale(p_id, (c->>'user_id')::uuid, c->>'name');
    IF NOT COALESCE((v_sale->>'success')::boolean, false) THEN
      RAISE EXCEPTION 'The sale could not be made: %', COALESCE(v_sale->>'message', v_sale->>'error'); END IF;
  END IF;
  RETURN jsonb_build_object('success', true, 'saf', public._saf_view(p_id));
END $function$;

-- redo: not for a transfer form (start a new transfer form instead)
CREATE OR REPLACE FUNCTION public.saf_supersede(p_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE c jsonb := public._saf_me(); v_old public.sale_approval_forms;
        v_no int; v_id uuid; v_blk jsonb; v_m jsonb; v_f jsonb;
BEGIN
  IF c IS NULL THEN RETURN jsonb_build_object('success', false, 'error', 'no_session'); END IF;
  IF NOT (c->>'prepare')::boolean THEN RETURN jsonb_build_object('success', false, 'error', 'forbidden'); END IF;
  SELECT * INTO v_old FROM public.sale_approval_forms
   WHERE id = p_id AND company_id = (c->>'company_id')::uuid FOR UPDATE;
  IF NOT FOUND THEN RETURN jsonb_build_object('success', false, 'error', 'not_found'); END IF;
  IF v_old.status NOT IN ('approved','rejected') THEN
    RETURN jsonb_build_object('success', false, 'error', 'not_supersedable',
      'message', 'Only an approved or rejected form can be redone.'); END IF;
  IF v_old.transfers_sale_id IS NOT NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'transfer_form',
      'message', 'A transfer form is not redone. Start a new transfer form for ' || v_old.unit_code || '.'); END IF;
  IF v_old.sale_id IS NOT NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'sale_exists',
      'message', 'The sale has already been made from this form. Change the sale, not the form.'); END IF;
  IF EXISTS (SELECT 1 FROM public.sale_approval_forms WHERE unit_id = v_old.unit_id AND status IN ('draft','submitted','verified')) THEN
    RETURN jsonb_build_object('success', false, 'error', 'open_form_exists',
      'message', 'This unit already has a form in progress.'); END IF;

  v_blk := public._saf_unit_block(v_old.unit_id);
  v_m   := public._saf_money(v_old.company_id, v_blk->>'unit_code');
  v_f := public._saf_compute(to_jsonb(v_old) || v_blk || jsonb_build_object('total_received', v_m->'total'));

  INSERT INTO public.saf_counters (company_id, last_no) VALUES (v_old.company_id, 1)
  ON CONFLICT (company_id) DO UPDATE SET last_no = public.saf_counters.last_no + 1
  RETURNING last_no INTO v_no;

  INSERT INTO public.sale_approval_forms (
    company_id, project_id, unit_id, reservation_id, saf_no, status, supersedes_id,
    unit_code, floor_label, block, area_sqft, rate_per_sqft, base_price,
    plan_type, standard_discount_pct, discount_amount, discount_pct, discount_reason,
    discount_approved_by, discount_approved_by_name, discount_beyond_standard,
    net_price, dp_pct, dp_amount, installment_count, installment_amount, first_due_date,
    balloon_amount, balloon_due_date, schedule_json, sale_date,
    buyer_name, buyer_relation, buyer_father, buyer_cnic, buyer_phone, buyer_address, buyer_current_address,
    reservation_buyer_name, buyer_name_reason, co_buyer, nominee,
    token_numbers, receipts, total_received, dp_balance, money_as_of,
    agent_id, agent_name, sub_agent_name, commission_standard_pct, commission_pct, commission_reason, commission_amount,
    prepared_by, prepared_by_name, prepared_at)
  VALUES (
    v_old.company_id, v_old.project_id, v_old.unit_id,
    (SELECT r.id FROM public.reservations r WHERE r.unit_id = v_old.unit_id AND r.status = 'active' ORDER BY r.created_at DESC LIMIT 1),
    'SAF-' || lpad(v_no::text, 4, '0'), 'draft', v_old.id,
    v_blk->>'unit_code', v_blk->>'floor_label', v_blk->>'block', (v_blk->>'area_sqft')::numeric,
    (v_blk->>'rate_per_sqft')::numeric, (v_blk->>'base_price')::numeric,
    v_f->>'plan_type', (v_f->>'standard_discount_pct')::numeric, (v_f->>'discount_amount')::numeric,
    (v_f->>'discount_pct')::numeric, v_old.discount_reason, v_old.discount_approved_by, v_old.discount_approved_by_name,
    (v_f->>'discount_beyond_standard')::boolean,
    (v_f->>'net_price')::numeric, (v_f->>'dp_pct')::numeric, (v_f->>'dp_amount')::numeric,
    (v_f->>'installment_count')::int, (v_f->>'installment_amount')::numeric, (v_f->>'first_due_date')::date,
    (v_f->>'balloon_amount')::numeric, (v_f->>'balloon_due_date')::date, v_f->'schedule_json', (v_f->>'sale_date')::date,
    v_old.buyer_name, v_old.buyer_relation, v_old.buyer_father, v_old.buyer_cnic, v_old.buyer_phone, v_old.buyer_address, v_old.buyer_current_address,
    v_old.reservation_buyer_name, v_old.buyer_name_reason, v_old.co_buyer, v_old.nominee,
    v_m->>'token_numbers', v_m->'receipts', (v_m->>'total')::numeric, (v_f->>'dp_balance')::numeric, now(),
    v_old.agent_id, v_old.agent_name, v_old.sub_agent_name, v_old.commission_standard_pct,
    (v_f->>'commission_pct')::numeric, v_old.commission_reason, (v_f->>'commission_amount')::numeric,
    (c->>'user_id')::uuid, c->>'name', now())
  RETURNING id INTO v_id;
  RETURN jsonb_build_object('success', true, 'saf', public._saf_view(v_id));
END $function$;

-- modify: the copy of a transfer form is an ordinary modification of the sale it made
CREATE OR REPLACE FUNCTION public.saf_modify_start(p_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE c jsonb := public._saf_me(); v_old public.sale_approval_forms; v_new public.sale_approval_forms;
        v_open uuid; v_no int; v_id uuid := gen_random_uuid(); v_now timestamptz := now();
BEGIN
  IF c IS NULL THEN RETURN jsonb_build_object('success', false, 'error', 'no_session'); END IF;
  IF NOT (c->>'prepare')::boolean THEN RETURN jsonb_build_object('success', false, 'error', 'forbidden'); END IF;
  SELECT * INTO v_old FROM public.sale_approval_forms
   WHERE id = p_id AND company_id = (c->>'company_id')::uuid FOR UPDATE;
  IF NOT FOUND THEN RETURN jsonb_build_object('success', false, 'error', 'not_found'); END IF;
  IF v_old.status <> 'approved' OR v_old.sale_id IS NULL OR v_old.superseded_by IS NOT NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'not_modifiable',
      'message', 'Only the current approved form of a sale can be modified.'); END IF;
  IF NOT EXISTS (SELECT 1 FROM public.sales s WHERE s.id = v_old.sale_id AND s.status = 'active'
                    AND s.unit_id = v_old.unit_id AND s.saf_id = v_old.id) THEN
    RETURN jsonb_build_object('success', false, 'error', 'sale_moved',
      'message', 'The sale on this form is no longer active on ' || v_old.unit_code || ' with this form.'); END IF;

  -- a modification already open for this sale: open it
  SELECT id INTO v_open FROM public.sale_approval_forms WHERE modifies_sale_id = v_old.sale_id AND status = 'draft' LIMIT 1;
  IF v_open IS NOT NULL THEN
    RETURN jsonb_build_object('success', true, 'existing', true, 'saf', public._saf_view(v_open)); END IF;
  IF EXISTS (SELECT 1 FROM public.sale_approval_forms WHERE unit_id = v_old.unit_id AND status IN ('draft','submitted','verified')) THEN
    RETURN jsonb_build_object('success', false, 'error', 'open_form_exists',
      'message', 'This unit already has a form in progress.'); END IF;

  INSERT INTO public.saf_counters (company_id, last_no) VALUES (v_old.company_id, 1)
  ON CONFLICT (company_id) DO UPDATE SET last_no = public.saf_counters.last_no + 1
  RETURNING last_no INTO v_no;

  v_new := jsonb_populate_record(NULL::public.sale_approval_forms, to_jsonb(v_old) || jsonb_build_object(
    'id', v_id, 'saf_no', 'SAF-' || lpad(v_no::text, 4, '0'), 'status', 'draft',
    'supersedes_id', v_old.id, 'superseded_by', NULL, 'sale_id', NULL,
    'modifies_sale_id', v_old.sale_id, 'modify_reason', NULL, 'modify_changes', NULL,
    'transfers_sale_id', NULL, 'transfer', NULL, 'approval_request_id', NULL,   -- 20261217a
    'created_at', v_now, 'updated_at', v_now,
    'prepared_by', (c->>'user_id')::uuid, 'prepared_by_name', c->>'name', 'prepared_at', v_now,
    'submitted_by', NULL, 'submitted_by_name', NULL, 'submitted_at', NULL,
    'accounts_verified_by', NULL, 'accounts_verified_by_name', NULL, 'accounts_verified_at', NULL,
    'approved_by', NULL, 'approved_by_name', NULL, 'approved_at', NULL,
    'approved_by_sales_user', NULL, 'approved_by_approver', NULL,
    'rejected_by', NULL, 'rejected_by_name', NULL, 'rejected_at', NULL, 'reject_reason', NULL,
    'rejected_by_sales_user', NULL, 'rejected_by_approver', NULL,
    'filed_by', NULL, 'filed_by_name', NULL, 'filed_at', NULL,
    'pdf_path', NULL, 'pdf_sha256', NULL, 'snapshot', NULL, 'snapshot_hash', NULL));
  INSERT INTO public.sale_approval_forms SELECT v_new.*;
  RETURN jsonb_build_object('success', true, 'saf', public._saf_view(v_id));
END $function$;

-- the list: which forms are transfers
CREATE OR REPLACE FUNCTION public.saf_list(p_status text DEFAULT NULL::text, p_agent uuid DEFAULT NULL::uuid, p_floor text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE c jsonb := public._saf_me(); v_co uuid;
BEGIN
  IF c IS NULL THEN RETURN jsonb_build_object('success', false, 'error', 'no_session'); END IF;
  IF NOT ((c->>'prepare')::boolean OR (c->>'approve')::boolean OR (c->>'filing')::boolean) THEN
    RETURN jsonb_build_object('success', false, 'error', 'forbidden'); END IF;
  v_co := (c->>'company_id')::uuid;
  RETURN jsonb_build_object('success', true, 'enabled', public._saf_on(v_co), 'me', c,
    'waiting', jsonb_build_object(
       'director', (SELECT count(*) FROM public.sale_approval_forms WHERE company_id = v_co AND status IN ('submitted','verified')),
       'filing',   (SELECT count(*) FROM public.sale_approval_forms WHERE company_id = v_co AND status = 'approved' AND (filed_at IS NULL OR sale_id IS NULL)),
       'accounts', (SELECT count(*) FROM public.sale_approval_forms WHERE company_id = v_co AND status IN ('draft','rejected'))),
    'counts', (SELECT COALESCE(jsonb_object_agg(status, n), '{}'::jsonb) FROM (
                 SELECT status, count(*) n FROM public.sale_approval_forms
                  WHERE company_id = v_co AND public._saf_visible(c, status) GROUP BY 1) s),
    'rows', COALESCE((
      SELECT jsonb_agg(jsonb_build_object(
               'id', f.id, 'saf_no', f.saf_no, 'transfer', f.transfers_sale_id IS NOT NULL, 'status', f.status, 'unit_code', f.unit_code, 'floor_label', f.floor_label,
               'buyer_name', f.buyer_name, 'agent_name', f.agent_name, 'net_price', f.net_price,
               'total_received', f.total_received, 'prepared_by_name', f.prepared_by_name, 'updated_at', f.updated_at,
               'approved_at', f.approved_at, 'filed_at', f.filed_at,
               'sale_number', (SELECT s.sale_number FROM public.sales s WHERE s.id = f.sale_id),
               'flags', jsonb_array_length(public._saf_flags(to_jsonb(f))))
             ORDER BY f.updated_at DESC)
        FROM public.sale_approval_forms f
       WHERE f.company_id = v_co AND public._saf_visible(c, f.status)
         AND (p_status IS NULL OR f.status = p_status)
         AND (p_agent IS NULL OR f.agent_id = p_agent)
         AND (p_floor IS NULL OR f.floor_label = p_floor)), '[]'::jsonb),
    'agents', CASE WHEN (c->>'prepare')::boolean THEN COALESCE((
                 SELECT jsonb_agg(jsonb_build_object('id', a.id, 'name', a.full_name) ORDER BY a.full_name)
                   FROM public.agents a WHERE a.company_id = v_co
                    AND COALESCE(a.status, 'active') NOT IN ('inactive','blocked')), '[]'::jsonb) ELSE '[]'::jsonb END,
    'directors', CASE WHEN (c->>'prepare')::boolean THEN COALESCE((
                 SELECT jsonb_agg(jsonb_build_object('id', su.id, 'name', su.full_name) ORDER BY su.full_name)
                   FROM public.sales_users su WHERE su.company_id = v_co AND su.role = 'director'), '[]'::jsonb) ELSE '[]'::jsonb END,
    'units', CASE WHEN (c->>'prepare')::boolean THEN COALESCE((
      SELECT jsonb_agg(jsonb_build_object('id', u.id, 'unit_code', COALESCE(NULLIF(u.unit_code, ''), u.unit_no),
               'floor_label', u.floor_label, 'status', cs.status_name, 'buyer', r.client_name)
             ORDER BY u.floor_label, u.unit_no)
        FROM public.units u
        JOIN public.category_unit_statuses cs ON cs.id = u.status_id
        LEFT JOIN LATERAL (SELECT r2.client_name FROM public.reservations r2
                            WHERE r2.unit_id = u.id AND r2.status = 'active' ORDER BY r2.created_at DESC LIMIT 1) r ON true
       WHERE u.company_id = v_co
         AND cs.status_code IN ('SOLD_ENTRY_PENDING','HOLD','RESERVED','BOOKED','RESALE_REVIEW','SOLD')
         AND NOT EXISTS (SELECT 1 FROM public.sales s WHERE s.unit_id = u.id AND s.status = 'active')), '[]'::jsonb)
              ELSE '[]'::jsonb END);
END $function$;

-- approve: a transfer that came from a transfer form is made from the form
CREATE OR REPLACE FUNCTION public.approve_request(p_request_id uuid, p_comment text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_me public.app_users; v_req public.approval_requests; v_comment text := NULLIF(TRIM(p_comment),'');
  v_pl jsonb; v_rc integer; v_res jsonb; v_self boolean := false;
BEGIN
  v_me := public._rms_caller();
  IF v_me.id IS NULL THEN RETURN jsonb_build_object('success',false,'error','no_session'); END IF;
  IF NOT public._rms_is_admin(v_me) THEN
    RETURN jsonb_build_object('success',false,'error','forbidden','message','Only the Admin can approve.'); END IF;
  IF v_comment IS NULL THEN
    RETURN jsonb_build_object('success',false,'error','comment_required','message','A comment is required to approve.'); END IF;
  SELECT * INTO v_req FROM public.approval_requests WHERE id=p_request_id;
  IF NOT FOUND OR v_req.company_id <> v_me.company_id THEN RETURN jsonb_build_object('success',false,'error','not_found'); END IF;
  IF v_req.status <> 'pending' THEN RETURN jsonb_build_object('success',false,'error','not_pending','message','Already '||v_req.status||'.'); END IF;

  IF v_req.requested_by = v_me.id THEN
    IF EXISTS (SELECT 1 FROM public.app_users
               WHERE company_id = v_me.company_id AND status = 'active'
                 AND role IN ('owner','admin') AND id <> v_me.id) THEN
      RETURN jsonb_build_object('success',false,'error','self_approval_blocked',
        'message','You created this request — a different Admin must approve it.');
    END IF;
    v_self := true;
  END IF;

  v_pl := COALESCE(v_req.payload, '{}'::jsonb);

  CASE v_req.request_type
    WHEN 'discount' THEN
      UPDATE public.sales SET discount_amount=(v_pl->>'discount_amount')::numeric, updated_at=now()
        WHERE id=v_req.entity_id AND company_id=v_req.company_id;
      GET DIAGNOSTICS v_rc=ROW_COUNT; IF v_rc=0 THEN RAISE EXCEPTION 'entity_not_found_or_cross_company'; END IF;
    WHEN 'price_revision' THEN
      UPDATE public.sales SET net_amount=(v_pl->>'net_amount')::numeric, updated_at=now()
        WHERE id=v_req.entity_id AND company_id=v_req.company_id;
      GET DIAGNOSTICS v_rc=ROW_COUNT; IF v_rc=0 THEN RAISE EXCEPTION 'entity_not_found_or_cross_company'; END IF;
    WHEN 'refund' THEN
      UPDATE public.payments SET status='refunded', refund_amount=(v_pl->>'refund_amount')::numeric, updated_at=now()
        WHERE id=v_req.entity_id AND company_id=v_req.company_id;
      GET DIAGNOSTICS v_rc=ROW_COUNT; IF v_rc=0 THEN RAISE EXCEPTION 'entity_not_found_or_cross_company'; END IF;
    WHEN 'dnd' THEN
      UPDATE public.clients SET dnd_status=true, updated_at=now()
        WHERE id=v_req.entity_id AND company_id=v_req.company_id;
      GET DIAGNOSTICS v_rc=ROW_COUNT; IF v_rc=0 THEN RAISE EXCEPTION 'entity_not_found_or_cross_company'; END IF;
    WHEN 'blacklist' THEN
      UPDATE public.clients SET is_blacklisted=true, updated_at=now()
        WHERE id=v_req.entity_id AND company_id=v_req.company_id;
      GET DIAGNOSTICS v_rc=ROW_COUNT; IF v_rc=0 THEN RAISE EXCEPTION 'entity_not_found_or_cross_company'; END IF;
    WHEN 'payment_void' THEN
      SELECT public._cancel_payment_core((v_pl->>'payment_id')::uuid, v_req.company_id, v_me.id) INTO v_res;
      IF NOT COALESCE((v_res->>'success')::boolean,false) THEN RAISE EXCEPTION 'payment_void_apply_failed: %', COALESCE(v_res->>'error',v_res->>'message','unknown'); END IF;
    WHEN 'payment_backdate' THEN
      SELECT public._edit_payment_meta_core((v_pl->>'payment_id')::uuid, v_req.company_id,
        NULLIF(v_pl->>'payment_date','')::date, v_pl->>'payment_method', v_pl->>'reference_no',
        v_pl->>'bank_name', NULLIF(v_pl->>'bank_id','')::uuid, v_pl->>'notes', v_me.id) INTO v_res;
      IF NOT COALESCE((v_res->>'success')::boolean,false) THEN RAISE EXCEPTION 'payment_backdate_apply_failed: %', COALESCE(v_res->>'error',v_res->>'message','unknown'); END IF;
    WHEN 'schedule_change' THEN
      SELECT public._edit_installment_schedule_core((v_pl->>'sale_id')::uuid, v_req.company_id, COALESCE(v_pl->'schedule','[]'::jsonb)) INTO v_res;
      IF NOT COALESCE((v_res->>'success')::boolean,false) THEN RAISE EXCEPTION 'schedule_change_apply_failed: %', COALESCE(v_res->>'error',v_res->>'message','unknown'); END IF;
    WHEN 'client_status' THEN
      SELECT public._set_client_status_core((v_pl->>'client_id')::uuid, v_req.company_id, v_pl->>'status') INTO v_res;
      IF NOT COALESCE((v_res->>'success')::boolean,false) THEN RAISE EXCEPTION 'client_status_apply_failed: %', COALESCE(v_res->>'error',v_res->>'message','unknown'); END IF;
    WHEN 'legal_delete' THEN
      SELECT public._delete_legal_case_core((v_pl->>'case_id')::uuid, v_req.company_id) INTO v_res;
      IF NOT COALESCE((v_res->>'success')::boolean,false) THEN RAISE EXCEPTION 'legal_delete_apply_failed: %', COALESCE(v_res->>'error',v_res->>'message','unknown'); END IF;
    WHEN 'sale_edit' THEN
      SELECT public._edit_sale_core((v_pl->>'sale_id')::uuid, v_req.company_id, COALESCE(v_pl->'fields','{}'::jsonb)) INTO v_res;
      IF NOT COALESCE((v_res->>'success')::boolean,false) THEN RAISE EXCEPTION 'sale_edit_apply_failed: %', COALESCE(v_res->>'error',v_res->>'message','unknown'); END IF;
    WHEN 'sale_create' THEN
      SELECT public._create_sale_with_schedule_core(v_pl->'sale', COALESCE(v_pl->'installments','[]'::jsonb)) INTO v_res;
      IF NOT COALESCE((v_res->>'success')::boolean,false) THEN RAISE EXCEPTION 'sale_create_apply_failed: %', COALESCE(v_res->>'error',v_res->>'message','unknown'); END IF;
    WHEN 'cancellation' THEN
      IF NOT EXISTS (SELECT 1 FROM public.units WHERE id=v_req.entity_id AND company_id=v_req.company_id) THEN RAISE EXCEPTION 'entity_not_found_or_cross_company'; END IF;
      SELECT public._execute_unit_cancellation_core(
        p_company_id=>v_req.company_id, p_unit_id=>(v_pl->>'unit_id')::uuid, p_project_id=>(v_pl->>'project_id')::uuid,
        p_sale_id=>(v_pl->>'sale_id')::uuid, p_client_id=>(v_pl->>'client_id')::uuid, p_agent_id=>(v_pl->>'agent_id')::uuid,
        p_cancellation_date=>(v_pl->>'cancellation_date')::date, p_effective_date=>(v_pl->>'effective_date')::date,
        p_cancellation_type=>v_pl->>'cancellation_type', p_reason_category=>v_pl->>'reason_category', p_detailed_reason=>v_pl->>'detailed_reason',
        p_overdue_count=>COALESCE((v_pl->>'overdue_count')::int,0), p_days_past_due=>COALESCE((v_pl->>'days_past_due')::int,0),
        p_notices_sent=>COALESCE((v_pl->>'notices_sent')::int,0), p_last_notice_date=>(v_pl->>'last_notice_date')::date,
        p_legal_action=>COALESCE((v_pl->>'legal_action')::boolean,false), p_total_paid=>COALESCE((v_pl->>'total_paid')::numeric,0),
        p_booking_forfeiture=>COALESCE((v_pl->>'booking_forfeiture')::numeric,0), p_cancellation_charges=>COALESCE((v_pl->>'cancellation_charges')::numeric,0),
        p_late_penalty=>COALESCE((v_pl->>'late_penalty')::numeric,0), p_processing_fee=>COALESCE((v_pl->>'processing_fee')::numeric,0),
        p_other_deductions=>COALESCE((v_pl->>'other_deductions')::numeric,0), p_other_deductions_note=>v_pl->>'other_deductions_note',
        p_net_refund=>COALESCE((v_pl->>'net_refund')::numeric,0), p_refund_method=>v_pl->>'refund_method',
        p_refund_payment_mode=>v_pl->>'refund_payment_mode', p_refund_bank_id=>(v_pl->>'refund_bank_id')::uuid,
        p_refund_reference=>v_pl->>'refund_reference', p_refund_date=>(v_pl->>'refund_date')::date,
        p_expected_refund_date=>(v_pl->>'expected_refund_date')::date, p_refund_notes=>v_pl->>'refund_notes',
        p_agent_commission_total=>COALESCE((v_pl->>'agent_commission_total')::numeric,0), p_agent_commission_paid=>COALESCE((v_pl->>'agent_commission_paid')::numeric,0),
        p_agent_commission_pending=>COALESCE((v_pl->>'agent_commission_pending')::numeric,0), p_commission_action=>COALESCE(v_pl->>'commission_action','no_clawback'),
        p_commission_recovery_amt=>COALESCE((v_pl->>'commission_recovery_amt')::numeric,0), p_commission_recovery_method=>v_pl->>'commission_recovery_method',
        p_commission_notes=>v_pl->>'commission_notes', p_client_flag=>COALESCE(v_pl->>'client_flag','none'),
        p_blacklist_reason=>v_pl->>'blacklist_reason', p_initiated_by=>COALESCE(v_pl->>'initiated_by', v_me.id::text), p_notes=>v_pl->>'notes'
      ) INTO v_res;
      IF NOT COALESCE((v_res->>'success')::boolean,false) THEN RAISE EXCEPTION 'cancellation_apply_failed: %', COALESCE(v_res->>'error',v_res->>'message','unknown'); END IF;
    WHEN 'transfer' THEN
      IF v_pl ? 'saf_id' THEN   -- 20261217a: a transfer form
        v_res := public._saf_transfer_apply((v_pl->>'saf_id')::uuid, v_me.id, v_me.full_name);
        IF NOT COALESCE((v_res->>'success')::boolean,false) THEN RAISE EXCEPTION 'transfer_apply_failed: %', COALESCE(v_res->>'message',v_res->>'error','unknown'); END IF;
      ELSE
      IF NOT EXISTS (SELECT 1 FROM public.units WHERE id=v_req.entity_id AND company_id=v_req.company_id) THEN RAISE EXCEPTION 'entity_not_found_or_cross_company'; END IF;
      SELECT public._execute_unit_transfer_v2_core(
        p_company_id=>v_req.company_id, p_transfer_date=>(v_pl->>'transfer_date')::date, p_unit_id=>(v_pl->>'unit_id')::uuid,
        p_project_id=>(v_pl->>'project_id')::uuid, p_old_sale_id=>(v_pl->>'old_sale_id')::uuid, p_old_client_id=>(v_pl->>'old_client_id')::uuid,
        p_old_total_paid=>COALESCE((v_pl->>'old_total_paid')::numeric,0), p_old_outstanding=>COALESCE((v_pl->>'old_outstanding')::numeric,0),
        p_old_sale_price=>COALESCE((v_pl->>'old_sale_price')::numeric,0), p_old_close_note=>v_pl->>'old_close_note',
        p_new_client_id=>(v_pl->>'new_client_id')::uuid, p_new_sale=>COALESCE(v_pl->'new_sale','{}'::jsonb), p_installments=>COALESCE(v_pl->'installments','[]'::jsonb),
        p_transfer_fee=>COALESCE((v_pl->>'transfer_fee')::numeric,0), p_documentation_charges=>COALESCE((v_pl->>'documentation_charges')::numeric,0),
        p_other_charges=>COALESCE((v_pl->>'other_charges')::numeric,0), p_other_charges_desc=>v_pl->>'other_charges_desc',
        p_charges_paid_by=>COALESCE(v_pl->>'charges_paid_by','new'), p_charges_payment_method=>v_pl->>'charges_payment_method',
        p_charges_reference=>v_pl->>'charges_reference', p_agent_id=>(v_pl->>'agent_id')::uuid, p_commission_rate=>COALESCE((v_pl->>'commission_rate')::numeric,0),
        p_notes=>v_pl->>'notes', p_created_by=>COALESCE(v_pl->>'created_by', v_me.id::text)
      ) INTO v_res;
      IF NOT COALESCE((v_res->>'success')::boolean,false) THEN RAISE EXCEPTION 'transfer_apply_failed: %', COALESCE(v_res->>'error',v_res->>'message','unknown'); END IF;
      END IF;
    WHEN 'unit_change' THEN
      IF NOT EXISTS (SELECT 1 FROM public.units WHERE id=v_req.entity_id AND company_id=v_req.company_id) THEN RAISE EXCEPTION 'entity_not_found_or_cross_company'; END IF;
      SELECT public._execute_unit_change_core(
        p_company_id=>v_req.company_id, p_change_date=>(v_pl->>'change_date')::date, p_project_id=>(v_pl->>'project_id')::uuid,
        p_sale_id=>(v_pl->>'sale_id')::uuid, p_client_id=>(v_pl->>'client_id')::uuid,
        p_old_unit_id=>(v_pl->>'old_unit_id')::uuid, p_new_unit_id=>(v_pl->>'new_unit_id')::uuid,
        p_price_per_sqft=>COALESCE((v_pl->>'price_per_sqft')::numeric,0), p_area_sqft=>COALESCE((v_pl->>'area_sqft')::numeric,0),
        p_discount=>COALESCE((v_pl->>'discount')::numeric,0), p_installments=>COALESCE(v_pl->'installments','[]'::jsonb),
        p_change_fee=>COALESCE((v_pl->>'change_fee')::numeric,0), p_documentation_charges=>COALESCE((v_pl->>'documentation_charges')::numeric,0),
        p_other_charges=>COALESCE((v_pl->>'other_charges')::numeric,0), p_other_charges_desc=>v_pl->>'other_charges_desc',
        p_charges_paid_by=>COALESCE(v_pl->>'charges_paid_by','client'), p_charges_payment_method=>v_pl->>'charges_payment_method',
        p_charges_reference=>v_pl->>'charges_reference',
        p_reason=>v_pl->>'reason', p_notes=>v_pl->>'notes', p_created_by=>COALESCE(v_pl->>'created_by', v_me.id::text)
      ) INTO v_res;
      IF NOT COALESCE((v_res->>'success')::boolean,false) THEN RAISE EXCEPTION 'unit_change_apply_failed: %', COALESCE(v_res->>'error',v_res->>'message','unknown'); END IF;
    ELSE RAISE EXCEPTION 'unsupported_request_type';
  END CASE;

  UPDATE public.approval_requests SET status='approved', decided_by=v_me.id, decided_at=now(), decision_comment=v_comment WHERE id=p_request_id;
  INSERT INTO public.approval_request_comments (company_id, request_id, author_id, action, comment)
  VALUES (v_me.company_id, p_request_id, v_me.id, 'approved', v_comment);
  INSERT INTO public.audit_logs (company_id, table_name, record_id, action, new_data, changed_by, changed_by_name, changed_by_role, is_sensitive, module, reason)
  VALUES (v_req.company_id, v_req.entity_table, v_req.entity_id::text, 'approval_applied',
          v_pl || jsonb_build_object('_self_approved', v_self), v_me.id, v_me.full_name, v_me.role, true, 'approvals',
          CASE WHEN v_self THEN 'self_approved_sole_admin:'||v_req.request_type ELSE v_req.request_type END);
  RETURN jsonb_build_object('success',true,'status','approved','entity_table',v_req.entity_table,'entity_id',v_req.entity_id,'applied',true,'self_approved',v_self);
EXCEPTION WHEN OTHERS THEN
  RETURN jsonb_build_object('success',false,'error','apply_failed','message',SQLERRM);
END; $function$;

-- send back: the transfer form is marked rejected with the reason
CREATE OR REPLACE FUNCTION public.reject_request(p_request_id uuid, p_comment text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v_me public.app_users; v_req public.approval_requests; v_comment text := NULLIF(TRIM(p_comment),'');
BEGIN
  v_me := public._rms_caller();
  IF v_me.id IS NULL THEN RETURN jsonb_build_object('success',false,'error','no_session'); END IF;
  IF NOT public._rms_is_admin(v_me) THEN
    RETURN jsonb_build_object('success',false,'error','forbidden','message','Only the Admin can reject.'); END IF;
  IF v_comment IS NULL THEN
    RETURN jsonb_build_object('success',false,'error','comment_required','message','A comment is required to reject.'); END IF;
  SELECT * INTO v_req FROM public.approval_requests WHERE id=p_request_id;
  IF NOT FOUND OR v_req.company_id <> v_me.company_id THEN
    RETURN jsonb_build_object('success',false,'error','not_found'); END IF;
  IF v_req.status <> 'pending' THEN
    RETURN jsonb_build_object('success',false,'error','not_pending','message','Already '||v_req.status||'.'); END IF;
  UPDATE public.approval_requests
     SET status='rejected', decided_by=v_me.id, decided_at=now(), decision_comment=v_comment
   WHERE id=p_request_id;
  INSERT INTO public.approval_request_comments (company_id, request_id, author_id, action, comment)
  VALUES (v_me.company_id, p_request_id, v_me.id, 'rejected', v_comment);
  IF v_req.request_type = 'transfer' AND v_req.payload ? 'saf_id' THEN   -- 20261217a
    UPDATE public.sale_approval_forms SET status = 'rejected', rejected_by = v_me.id, rejected_by_name = v_me.full_name,
           rejected_at = now(), reject_reason = v_comment, updated_at = now()
     WHERE id = (v_req.payload->>'saf_id')::uuid AND status IN ('submitted','verified');
  END IF;
  RETURN jsonb_build_object('success',true,'status','rejected');
EXCEPTION WHEN OTHERS THEN RETURN jsonb_build_object('success',false,'error','server_error','message',SQLERRM);
END; $function$;
