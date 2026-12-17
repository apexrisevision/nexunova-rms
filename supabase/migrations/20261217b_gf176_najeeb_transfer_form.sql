-- APPLIED 2026-12-17 as version 20261217110120 (Rashid: "yes").
-- 20261217b: GF-176 - a transfer form for Najeeb Ullah's file (SAL-2026-0040), so his details can be written on it.
-- The transfer Subhan Ullah (SAL-2026-0018) -> Najeeb Ullah was made on 15-Dec-2026 (TRF-2026-0001) on the old
-- Transfer Unit screen, which made no form. With no form the new owner's photo, S/O and nominee (with photo) have
-- nowhere to go, and SAF-0021 (Subhan's form) rightly refuses Modify. This files the transfer as it was made: an
-- approved transfer form on SAL-2026-0040, figures read from the sale, its schedule, its carried money and
-- TRF-2026-0001; nothing on the sale, the schedule, the money or the unit changes. Naseer then opens it, presses
-- Modify, and adds the missing details; Modify writes them to the client and the sale as on any form.
-- Commission stays 5% to Waqar Landlord (Rashid's decision, 17-Dec-2026). The 50,000 fee is written on the form as
-- not received; no receivable is made here. Asked for by Rashid Manzoor (CFO), 17-Dec-2026.

DO $m$
DECLARE co constant uuid := '96d210e7-e63b-4ef0-b1d0-74e622eac7ce';
        s public.sales; o public.sales; t public.unit_transfers; cl public.clients; ar public.approval_requests;
        by_id uuid; by_name text; v_blk jsonb; v_m jsonb; v_sched jsonb; v_no int; v_id uuid := gen_random_uuid();
        v_tr jsonb; v_row public.sale_approval_forms; v_snap jsonb;
BEGIN
  SELECT * INTO s FROM public.sales WHERE company_id = co AND sale_number = 'SAL-2026-0040' FOR UPDATE;
  IF NOT FOUND OR s.status <> 'active' THEN RAISE EXCEPTION '20261217b: SAL-2026-0040 is not running'; END IF;
  IF s.saf_id IS NOT NULL THEN RAISE EXCEPTION '20261217b: SAL-2026-0040 already has a form'; END IF;
  SELECT * INTO o FROM public.sales WHERE id = s.transferred_from_sale_id;
  SELECT * INTO t FROM public.unit_transfers WHERE company_id = co AND new_sale_id = s.id;
  IF t.id IS NULL OR t.transfer_voucher_no <> 'TRF-2026-0001' THEN RAISE EXCEPTION '20261217b: TRF-2026-0001 not found'; END IF;
  SELECT * INTO cl FROM public.clients WHERE id = s.client_id;
  SELECT * INTO ar FROM public.approval_requests
   WHERE company_id = co AND request_type = 'transfer' AND entity_id = s.unit_id AND status = 'approved'
   ORDER BY decided_at DESC LIMIT 1;
  SELECT id, full_name INTO by_id, by_name FROM public.app_users WHERE id = COALESCE(ar.decided_by, t.created_by::uuid);
  IF EXISTS (SELECT 1 FROM public.sale_approval_forms WHERE unit_id = s.unit_id AND status IN ('draft','submitted','verified')) THEN
    RAISE EXCEPTION '20261217b: GF-176 has a form in progress'; END IF;

  v_blk := public._saf_unit_block(s.unit_id);
  v_m   := public._saf_transfer_money(s.id);
  SELECT jsonb_agg(jsonb_build_object('due_date', i.due_date, 'amount_due', i.amount_due,
           'installment_type', i.installment_type, 'installment_number', i.installment_number) ORDER BY i.installment_number)
    INTO v_sched FROM public.installments i WHERE i.sale_id = s.id;
  IF abs((SELECT sum((e->>'amount_due')::numeric) FROM jsonb_array_elements(v_sched) e) - s.net_amount) > 1 THEN
    RAISE EXCEPTION '20261217b: the schedule does not add up to the price'; END IF;

  INSERT INTO public.saf_counters (company_id, last_no) VALUES (co, 1)
  ON CONFLICT (company_id) DO UPDATE SET last_no = public.saf_counters.last_no + 1
  RETURNING last_no INTO v_no;

  v_tr := jsonb_build_object(
    'old_sale_id', o.id, 'old_sale_no', o.sale_number, 'old_client_id', o.client_id,
    'old_client_name', (SELECT btrim(full_name) FROM public.clients WHERE id = o.client_id),
    'old_price', t.old_sale_price, 'old_received', t.old_total_paid,
    'old_agent_name', (SELECT full_name FROM public.agents WHERE id = o.agent_id), 'old_unpaid', NULL,
    'fee', t.transfer_fee, 'doc_charges', t.documentation_charges, 'fee_paid_by', t.charges_paid_by,
    'fee_received', false, 'fee_voucher', NULL, 'note', t.notes,
    'voucher_no', t.transfer_voucher_no, 'carried', (v_m->>'total')::numeric, 'new_sale_no', s.sale_number,
    'filed_after', 'Made on the Transfer Unit screen on 15-Dec-2026; this form filed on 17-Dec-2026 (20261217b)');

  INSERT INTO public.sale_approval_forms (
    id, company_id, project_id, unit_id, saf_no, status, transfers_sale_id, transfer, approval_request_id, approval_route,
    unit_code, floor_label, block, area_sqft, rate_per_sqft, base_price,
    plan_type, standard_discount_pct, discount_amount, discount_pct, discount_beyond_standard, net_price, dp_pct, dp_amount,
    installment_count, installment_amount, first_due_date, schedule_json, sale_date,
    buyer_name, buyer_cnic, buyer_phone, buyer_address, nominee,
    receipts, total_received, dp_balance, money_as_of,
    agent_id, agent_name, commission_standard_pct, commission_pct, commission_reason, commission_amount, commission_payable_when,
    prepared_by, prepared_by_name, prepared_at, submitted_by, submitted_by_name, submitted_at,
    accounts_verified_by, accounts_verified_by_name, accounts_verified_at,
    approved_by, approved_by_name, approved_at, sale_id, filed_by, filed_by_name, filed_at)
  VALUES (
    v_id, co, s.project_id, s.unit_id, 'SAF-' || lpad(v_no::text, 4, '0'), 'draft', o.id, v_tr, ar.id, 'director',
    v_blk->>'unit_code', v_blk->>'floor_label', v_blk->>'block', s.area_sqft, s.price_per_sqft, s.total_amount,
    'standard', 0, 0, 0, false, s.net_amount, round(s.down_payment * 100 / s.net_amount, 2), s.down_payment,
    s.installment_count, (SELECT amount_due FROM public.installments WHERE sale_id = s.id AND installment_number = 1),
    (SELECT due_date FROM public.installments WHERE sale_id = s.id AND installment_number = 1), v_sched, s.sale_date,
    btrim(cl.full_name), cl.cnic, cl.phone_primary, cl.address, NULL,
    v_m->'receipts', (v_m->>'total')::numeric, GREATEST(s.down_payment - (v_m->>'total')::numeric, 0), t.created_at,
    s.agent_id, (SELECT full_name FROM public.agents WHERE id = s.agent_id), s.commission_rate, s.commission_rate,
    'Kept on the transfer (Rashid, 17-Dec-2026)', trunc(s.net_amount * s.commission_rate / 100),   -- 5,87,042, as accrued
    'After the down payment is fully received and the sale entry is made',
    by_id, by_name, t.created_at, by_id, by_name, t.created_at, by_id, by_name, t.created_at,
    by_id, by_name, COALESCE(ar.decided_at, t.created_at), s.id, by_id, by_name, now());

  -- approved with its fingerprint, as an approved transfer form is
  SELECT * INTO v_row FROM public.sale_approval_forms WHERE id = v_id;
  v_snap := (to_jsonb(v_row) || jsonb_build_object('status', 'approved'))
            - ARRAY['snapshot','snapshot_hash','pdf_sha256','pdf_path','sale_id','superseded_by','updated_at','status',
                    'filed_by','filed_by_name','filed_at'];
  UPDATE public.sale_approval_forms SET status = 'approved', snapshot = v_snap,
         snapshot_hash = encode(sha256(convert_to(v_snap::text, 'UTF8')), 'hex'), updated_at = now()
   WHERE id = v_id;

  PERFORM set_config('rms.audit_reason', 'SAF-' || lpad(v_no::text, 4, '0') || ' files TRF-2026-0001 on SAL-2026-0040 (20261217b, Rashid)', true);
  UPDATE public.sales SET saf_id = v_id WHERE id = s.id;
  RAISE NOTICE '20261217b: % on %', 'SAF-' || lpad(v_no::text, 4, '0'), s.sale_number;
END $m$;
