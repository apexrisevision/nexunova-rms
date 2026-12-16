-- 20261215b: a transfer carries the money the old file received into the new file (Rashid, 15-Dec-2026:
-- "first file mai jo amount receive hoi hai wo new file mai move honi chahiye"). Chosen: a carry-forward entry,
-- not moving the receipts - the old file keeps its real receipts in its history and shows
-- "Transferred to <new sale> -amount"; the new file shows "Brought from <old sale> +amount". It is a row in
-- unit_amount_shifts, which every balance surface already reads by sale (client ledger, account statement,
-- unit summary, units cache, recovery position).
--
-- 1. _transfer_carry_money(old sale, new sale): carries (receipts - shifted out + shifted in) of the old file and
--    marks the new file's schedule paid with it, down payment first, then instalments in order.
-- 2. The transfer itself no longer marks the new down payment paid out of nothing (it did: GF-176's new file showed
--    35,22,255 paid with no money behind it); it calls 1 instead. Built on 20261215a (old sale closes 'completed').
-- 3. Awami GF-176, transferred today (TRF-2026-0001, SAL-2026-0018 Subhan Ullah -> SAL-2026-0040 Najeeb Ullah):
--    32,10,000 carried; down payment 35,22,255 -> 32,10,000 paid, 3,12,255 still due.
-- 4. The client ledger stops charging a file closed by transfer for the instalments the new buyer took over.
-- Requested and approved by Rashid Manzoor (CFO) in chat, 15-Dec-2026.

CREATE OR REPLACE FUNCTION public._transfer_carry_money(p_company_id uuid, p_old_sale_id uuid, p_new_sale_id uuid,
                                                       p_date date, p_voucher text)
 RETURNS numeric
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v_old public.sales; v_new public.sales; v_amt numeric; v_left numeric; i record; v_pay numeric;
BEGIN
  SELECT * INTO v_old FROM public.sales WHERE id = p_old_sale_id AND company_id = p_company_id;
  SELECT * INTO v_new FROM public.sales WHERE id = p_new_sale_id AND company_id = p_company_id;
  IF v_old.id IS NULL OR v_new.id IS NULL THEN RETURN 0; END IF;
  -- the same sum shift_unit_amount calls 'available': receipts, less what already left, plus what came in
  v_amt := COALESCE((SELECT sum(amount) FROM public.payments WHERE sale_id = v_old.id AND status <> 'cancelled'), 0)
         - COALESCE((SELECT sum(amount) FROM public.unit_amount_shifts WHERE from_sale_id = v_old.id), 0)
         + COALESCE((SELECT sum(amount) FROM public.unit_amount_shifts WHERE to_sale_id = v_old.id), 0);
  IF v_amt <= 0 THEN RETURN 0; END IF;

  INSERT INTO public.unit_amount_shifts (company_id, from_sale_id, to_sale_id, from_unit_id, to_unit_id,
         from_client_id, to_client_id, amount, shift_date, narration, created_by)
  VALUES (p_company_id, v_old.id, v_new.id, v_old.unit_id, v_new.unit_id, v_old.client_id, v_new.client_id, v_amt,
          COALESCE(p_date, CURRENT_DATE),
          format('Brought forward on transfer %s: received on %s (%s), carried to %s (%s)', COALESCE(p_voucher, ''),
                 v_old.sale_number, (SELECT btrim(full_name) FROM public.clients WHERE id = v_old.client_id),
                 v_new.sale_number, (SELECT btrim(full_name) FROM public.clients WHERE id = v_new.client_id)),
          (public._rms_caller()).id);

  -- the new schedule is paid with it: down payment first, then the instalments in order
  v_left := v_amt;
  FOR i IN SELECT id, amount_due, amount_paid FROM public.installments
            WHERE sale_id = v_new.id AND status <> 'cancelled'
            ORDER BY (installment_type = 'down_payment') DESC, installment_number, due_date LOOP
    EXIT WHEN v_left <= 0;
    v_pay := LEAST(GREATEST(COALESCE(i.amount_due, 0) - COALESCE(i.amount_paid, 0), 0), v_left);
    CONTINUE WHEN v_pay <= 0;
    UPDATE public.installments
       SET amount_paid = COALESCE(amount_paid, 0) + v_pay,
           status = CASE WHEN COALESCE(amount_paid, 0) + v_pay >= amount_due THEN 'paid' ELSE 'partial' END,
           updated_at = now()
     WHERE id = i.id;
    v_left := v_left - v_pay;
  END LOOP;
  RETURN v_amt;
END $function$;
REVOKE ALL ON FUNCTION public._transfer_carry_money(uuid, uuid, uuid, date, text) FROM PUBLIC, anon, authenticated;

-- 2. the transfer
CREATE OR REPLACE FUNCTION public._execute_unit_transfer_v2_core(p_company_id uuid, p_transfer_date date, p_unit_id uuid, p_project_id uuid, p_old_sale_id uuid, p_old_client_id uuid, p_old_total_paid numeric, p_old_outstanding numeric, p_old_sale_price numeric, p_old_close_note text, p_new_client_id uuid, p_new_sale jsonb, p_installments jsonb DEFAULT '[]'::jsonb, p_transfer_fee numeric DEFAULT 0, p_documentation_charges numeric DEFAULT 0, p_other_charges numeric DEFAULT 0, p_other_charges_desc text DEFAULT NULL::text, p_charges_paid_by text DEFAULT 'new'::text, p_charges_payment_method text DEFAULT NULL::text, p_charges_reference text DEFAULT NULL::text, p_agent_id uuid DEFAULT NULL::uuid, p_commission_rate numeric DEFAULT 0, p_notes text DEFAULT NULL::text, p_created_by text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
DECLARE
  v_voucher_no      text;
  v_new_sale_id     uuid;
  v_new_sale_number text;
  v_transfer_id     uuid;
  v_total_charges   numeric;
  v_net_amount      numeric;
  v_down_payment    numeric;
  v_inst            jsonb;
  v_voided          int;
  v_old_agent_id    uuid;
  v_unit_label      text;
  v_carried         numeric;
BEGIN
  v_voucher_no := public.generate_voucher_no(p_company_id, 'TRF');

  v_total_charges := COALESCE(p_transfer_fee,0) + COALESCE(p_documentation_charges,0) + COALESCE(p_other_charges,0);
  v_down_payment  := COALESCE((p_new_sale->>'down_payment')::numeric, 0);

  SELECT agent_id INTO v_old_agent_id
    FROM public.sales WHERE id = p_old_sale_id AND company_id = p_company_id;

  SELECT COALESCE(NULLIF(u.unit_no,''), u.unit_code, 'unit')
    INTO v_unit_label
    FROM public.units u WHERE u.id = p_unit_id AND u.company_id = p_company_id;

  UPDATE public.sales
     SET is_active   = false,
         status      = 'completed',   -- 20261215a: off the one-active-sale-per-unit index, so the new sale can stand
         closed_at   = NOW(),
         closure_reason = 'transferred',
         notes       = COALESCE(notes,'') ||
                       CASE WHEN COALESCE(notes,'') = '' THEN '' ELSE E'\n' END ||
                       '[Transferred on ' || p_transfer_date::text || ' — voucher ' || v_voucher_no || ']' ||
                       CASE WHEN p_old_close_note IS NULL OR p_old_close_note = '' THEN '' ELSE E'\n' || p_old_close_note END,
         updated_at  = NOW()
   WHERE id = p_old_sale_id AND company_id = p_company_id;

  UPDATE public.installments SET status='cancelled', updated_at=NOW()
   WHERE sale_id = p_old_sale_id AND company_id = p_company_id
     AND status IN ('pending','partial','overdue');
  GET DIAGNOSTICS v_voided = ROW_COUNT;

  INSERT INTO public.sales (
    company_id, sale_number, unit_id, client_id, agent_id,
    price_per_sqft, area_sqft, discount,
    down_payment, installment_count, sale_date,
    status, is_active, is_transfer, transferred_from_sale_id, project_id,
    commission_rate, notes, created_by, payment_plan_type
  ) VALUES (
    p_company_id, NULL, p_unit_id, p_new_client_id, p_agent_id,
    COALESCE((p_new_sale->>'price_per_sqft')::numeric,0),
    COALESCE((p_new_sale->>'area_sqft')::numeric,0),
    COALESCE((p_new_sale->>'discount')::numeric,0),
    v_down_payment,
    COALESCE((p_new_sale->>'installment_count')::int, 0),
    p_transfer_date,
    'active', true, true, p_old_sale_id, p_project_id,
    COALESCE(p_commission_rate, 0),
    p_new_sale->>'notes',
    NULL,
    COALESCE(p_new_sale->>'payment_plan_type','installment')
  ) RETURNING id, sale_number, net_amount INTO v_new_sale_id, v_new_sale_number, v_net_amount;

  v_net_amount := COALESCE(v_net_amount, 0);

  IF v_down_payment > 0 THEN
    INSERT INTO public.installments (
      company_id, sale_id, installment_number, installment_type, due_date,
      amount_due, amount_paid, status, notes
    ) VALUES (
      p_company_id, v_new_sale_id, 0, 'down_payment', p_transfer_date,
      v_down_payment, 0, 'pending', 'BOOKING (Transfer)'   -- 20261215b: paid only by money carried or received
    );
  END IF;

  IF jsonb_array_length(COALESCE(p_installments,'[]'::jsonb)) > 0 THEN
    FOR v_inst IN SELECT * FROM jsonb_array_elements(p_installments) LOOP
      INSERT INTO public.installments (
        company_id, sale_id, installment_number, installment_type,
        due_date, amount_due, amount_paid, status, notes
      ) VALUES (
        p_company_id, v_new_sale_id,
        COALESCE((v_inst->>'installment_number')::int, 1),
        COALESCE(v_inst->>'installment_type','installment'),
        (v_inst->>'due_date')::date,
        COALESCE((v_inst->>'amount_due')::numeric,0),
        0, 'pending',
        v_inst->>'notes'
      );
    END LOOP;
  END IF;

  INSERT INTO public.unit_transfers (
    company_id, transfer_voucher_no, transfer_date, unit_id, project_id,
    old_sale_id, old_client_id, old_total_paid, old_outstanding, old_sale_price,
    settlement_type, settlement_note,
    new_sale_id, new_client_id, new_sale_price,
    price_difference,
    margin_beneficiary, margin_to_old_client, margin_to_company,
    transfer_fee, documentation_charges, other_charges, other_charges_desc,
    total_transfer_charges, charges_paid_by,
    charges_payment_method, charges_reference,
    notes, created_by
  ) VALUES (
    p_company_id, v_voucher_no, p_transfer_date, p_unit_id, p_project_id,
    p_old_sale_id, p_old_client_id, p_old_total_paid, p_old_outstanding, p_old_sale_price,
    'direct', p_old_close_note,
    v_new_sale_id, p_new_client_id, v_net_amount,
    v_net_amount - COALESCE(p_old_sale_price,0),
    NULL, 0, 0,
    COALESCE(p_transfer_fee,0), COALESCE(p_documentation_charges,0),
    COALESCE(p_other_charges,0), p_other_charges_desc,
    v_total_charges, p_charges_paid_by,
    p_charges_payment_method, p_charges_reference,
    p_notes, p_created_by
  ) RETURNING id INTO v_transfer_id;

  -- 20261215b: the money the old file received goes with the unit to the new file
  v_carried := public._transfer_carry_money(p_company_id, p_old_sale_id, v_new_sale_id, p_transfer_date, v_voucher_no);

  UPDATE public.units
     SET origin_type = 'transferred',
         last_event_at = NOW(),
         updated_at = NOW()
   WHERE id = p_unit_id AND company_id = p_company_id;

  -- Old agent: nothing reversed (owner decision). Zero-amount marker so his ledger shows the unit left him.
  IF v_old_agent_id IS NOT NULL THEN
    INSERT INTO public.agent_transactions (
      company_id, project_id, agent_id, transaction_type, amount,
      related_sale_id, related_transfer_id, reference, notes, created_by
    ) VALUES (
      p_company_id, p_project_id, v_old_agent_id, 'unit_transferred', 0,
      p_old_sale_id, v_transfer_id, v_voucher_no,
      'Unit ' || COALESCE(v_unit_label,'—') || ' transferred to a new buyer on ' || p_transfer_date::text
        || '. Commission NOT reversed — record only.',
      p_created_by
    );
  END IF;

  -- New sale's agent accrues commission. project_id was missing before, which hid the row from
  -- non-admin users (list_agent_transactions filters by assigned project).
  IF p_agent_id IS NOT NULL AND COALESCE(p_commission_rate,0) > 0 THEN
    INSERT INTO public.agent_transactions (
      company_id, project_id, agent_id, transaction_type, amount,
      related_sale_id, related_transfer_id,
      reference, notes, created_by
    ) VALUES (
      p_company_id, p_project_id, p_agent_id, 'commission_accrued',
      ROUND(v_net_amount * p_commission_rate / 100.0, 2),
      v_new_sale_id, v_transfer_id,
      v_voucher_no, 'Transfer commission accrued', p_created_by
    );
  END IF;

  RETURN jsonb_build_object(
    'success',         true,
    'transfer_id',     v_transfer_id,
    'voucher_no',      v_voucher_no,
    'new_sale_id',     v_new_sale_id,
    'new_sale_number', v_new_sale_number,
    'old_installments_voided', v_voided,
    'carried',         v_carried
  );
EXCEPTION WHEN OTHERS THEN
  RETURN jsonb_build_object('success', false, 'error', SQLERRM, 'sqlstate', SQLSTATE);
END;
$function$;

-- 4. The client ledger: a file closed by transfer shows what the old client paid and what was carried to the new
--    file, and no longer the instalments the new buyer took over, so the old client's ledger closes at 0
--    (Subhan Ullah showed 74,63,500 owing on a unit he no longer holds). Only the two instalment filters change.
CREATE OR REPLACE FUNCTION public.get_client_ledger(p_client_id uuid, p_company_id uuid, p_from_date date DEFAULT NULL::date, p_to_date date DEFAULT NULL::date)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_rows jsonb; v_opening_balance numeric := 0;
  v_ob_debit numeric := 0; v_ob_credit numeric := 0;
  v_period_net numeric := 0; v_client_info jsonb;
  v_me public.app_users := public._rms_caller();
  v_all boolean := (v_me.id IS NULL) OR (v_me.company_id = p_company_id AND public._rms_is_admin(v_me));
  v_pids uuid[]; v_proj uuid;
BEGIN
  IF NOT v_all THEN
    SELECT COALESCE(array_agg(project_id), '{}'::uuid[]) INTO v_pids
    FROM public.user_project_assignments
    WHERE company_id = p_company_id AND user_id = v_me.id AND is_active;
  END IF;
  SELECT project_id INTO v_proj FROM public.clients WHERE id = p_client_id AND company_id = p_company_id;
  IF v_proj IS NULL OR (NOT v_all AND NOT (v_proj = ANY(v_pids))) THEN
    RETURN jsonb_build_object('success', true, 'client_info', '{}'::jsonb,
      'opening_balance', 0, 'rows', '[]'::jsonb, 'closing_balance', 0);
  END IF;
  SELECT jsonb_build_object('client_name', c.full_name, 'client_code', c.client_code,
    'projects', (SELECT STRING_AGG(DISTINCT pj.project_name, ', ' ORDER BY pj.project_name)
      FROM sales s2 JOIN projects pj ON pj.id = s2.project_id
      WHERE s2.client_id = p_client_id AND s2.company_id = p_company_id AND s2.status NOT IN ('cancelled')))
  INTO v_client_info FROM clients c WHERE c.id = p_client_id AND c.company_id = p_company_id;
  IF p_from_date IS NOT NULL THEN
    SELECT COALESCE(SUM(i.amount_due), 0) INTO v_ob_debit
    FROM installments i JOIN sales s ON s.id = i.sale_id
    WHERE i.company_id = p_company_id AND s.client_id = p_client_id
      AND s.status NOT IN ('cancelled','transferred')
      AND COALESCE(s.closure_reason, '') <> 'transferred'   -- 20261215b: a file closed by transfer owes nothing more
      AND i.due_date < p_from_date;
    v_ob_debit := v_ob_debit + COALESCE((SELECT SUM(sh.amount) FROM unit_amount_shifts sh
      JOIN sales s ON s.id = sh.from_sale_id
      WHERE sh.company_id = p_company_id AND s.client_id = p_client_id AND sh.shift_date < p_from_date), 0);
    SELECT COALESCE(SUM(p.amount), 0) INTO v_ob_credit
    FROM payments p JOIN sales s ON s.id = p.sale_id
    WHERE p.company_id = p_company_id AND p.client_id = p_client_id AND p.status != 'cancelled'
      AND s.status NOT IN ('cancelled','transferred')
      AND p.payment_date < p_from_date;
    v_ob_credit := v_ob_credit + COALESCE((SELECT SUM(sh.amount) FROM unit_amount_shifts sh
      JOIN sales s ON s.id = sh.to_sale_id
      WHERE sh.company_id = p_company_id AND s.client_id = p_client_id AND sh.shift_date < p_from_date), 0);
    v_opening_balance := v_ob_debit - v_ob_credit;
  END IF;
  SELECT jsonb_agg(to_jsonb(r)) INTO v_rows FROM (
    SELECT CASE i.installment_type WHEN 'down_payment' THEN 'DP-0' ELSE 'INS-' || LPAD(i.installment_number::text, 2, '0') END AS voucher_no,
      'DR' AS row_type, 1 AS row_order, i.due_date AS entry_date, i.created_at AS created_at,
      CASE i.installment_type WHEN 'down_payment' THEN 'Installment Due — Down Payment / Booking'
        ELSE 'Installment Due — ' || i.installment_number::text ||
          CASE WHEN i.installment_number % 100 BETWEEN 11 AND 13 THEN 'th'
            WHEN i.installment_number % 10 = 1 THEN 'st'
            WHEN i.installment_number % 10 = 2 THEN 'nd'
            WHEN i.installment_number % 10 = 3 THEN 'rd' ELSE 'th' END || ' Installment' END AS description,
      i.amount_due AS debit, NULL::numeric AS credit, NULL::text AS chq_no,
      NULL::text AS manual_no, s.sale_number AS sale_number,
      NULL::uuid AS payment_id
    FROM public.installments i JOIN public.sales s ON s.id = i.sale_id
    WHERE i.company_id = p_company_id AND s.client_id = p_client_id
      AND s.status NOT IN ('cancelled','transferred')
      AND COALESCE(s.closure_reason, '') <> 'transferred'   -- 20261215b: a file closed by transfer owes nothing more
      AND (p_from_date IS NULL OR i.due_date >= p_from_date)
      AND (p_to_date IS NULL OR i.due_date <= p_to_date)
    UNION ALL
    SELECT COALESCE(p.voucher_code, p.payment_code) AS voucher_no,
      'CR' AS row_type, 2 AS row_order, p.payment_date AS entry_date, p.created_at AS created_at,
      'Payment Received — ' || INITCAP(REPLACE(p.payment_method, '_', ' ')) ||
        CASE WHEN p.voucher_code IS NOT NULL THEN ' [' || p.voucher_code || ']'
          WHEN p.payment_code IS NOT NULL THEN ' [' || p.payment_code || ']' ELSE '' END AS description,
      NULL::numeric AS debit, p.amount AS credit,
      CASE WHEN LOWER(p.payment_method) IN ('pdc','cheque') THEN p.reference_no ELSE NULL END AS chq_no,
      p.manual_number AS manual_no, s.sale_number AS sale_number,
      p.id AS payment_id
    FROM public.payments p JOIN public.sales s ON s.id = p.sale_id
    WHERE p.company_id = p_company_id AND p.client_id = p_client_id AND p.status != 'cancelled'
      AND s.status NOT IN ('cancelled','transferred')
      AND (p_from_date IS NULL OR p.payment_date >= p_from_date)
      AND (p_to_date IS NULL OR p.payment_date <= p_to_date)
    UNION ALL
    SELECT 'ADJ-SHIFT' AS voucher_no, 'DR' AS row_type, 3 AS row_order, sh.shift_date AS entry_date, sh.created_at AS created_at,
      COALESCE(sh.narration, 'Amount shifted out') AS description,
      sh.amount AS debit, NULL::numeric AS credit, NULL::text AS chq_no,
      NULL::text AS manual_no, fs.sale_number AS sale_number, NULL::uuid AS payment_id
    FROM public.unit_amount_shifts sh JOIN public.sales fs ON fs.id = sh.from_sale_id
    WHERE sh.company_id = p_company_id AND fs.client_id = p_client_id
      AND (p_from_date IS NULL OR sh.shift_date >= p_from_date)
      AND (p_to_date IS NULL OR sh.shift_date <= p_to_date)
    UNION ALL
    SELECT 'ADJ-SHIFT' AS voucher_no, 'CR' AS row_type, 2 AS row_order, sh.shift_date AS entry_date, sh.created_at AS created_at,
      COALESCE(sh.narration, 'Amount shifted in') AS description,
      NULL::numeric AS debit, sh.amount AS credit, NULL::text AS chq_no,
      NULL::text AS manual_no, ts.sale_number AS sale_number, NULL::uuid AS payment_id
    FROM public.unit_amount_shifts sh JOIN public.sales ts ON ts.id = sh.to_sale_id
    WHERE sh.company_id = p_company_id AND ts.client_id = p_client_id
      AND (p_from_date IS NULL OR sh.shift_date >= p_from_date)
      AND (p_to_date IS NULL OR sh.shift_date <= p_to_date)
    ORDER BY entry_date NULLS LAST, created_at, row_order
  ) r;
  SELECT COALESCE(SUM(COALESCE((r->>'debit')::numeric, 0) - COALESCE((r->>'credit')::numeric, 0)), 0) INTO v_period_net
  FROM jsonb_array_elements(COALESCE(v_rows, '[]'::jsonb)) r;
  RETURN jsonb_build_object('success', true, 'client_info', COALESCE(v_client_info, '{}'::jsonb),
    'opening_balance', v_opening_balance, 'rows', COALESCE(v_rows, '[]'::jsonb),
    'closing_balance', v_opening_balance + v_period_net);
EXCEPTION WHEN OTHERS THEN
  RETURN jsonb_build_object('success', false, 'error', SQLERRM);
END;
$function$;

-- 3. GF-176 (Awami), transferred today before this existed. Guards: only while the new file has no receipt and
--    nothing has been carried yet, so a re-run does nothing.
DO $gf176$
DECLARE v_old uuid; v_new uuid;
BEGIN
  SELECT id INTO v_old FROM public.sales WHERE sale_number = 'SAL-2026-0018'
     AND company_id = '96d210e7-e63b-4ef0-b1d0-74e622eac7ce' AND closure_reason = 'transferred';
  SELECT id INTO v_new FROM public.sales WHERE sale_number = 'SAL-2026-0040'
     AND company_id = '96d210e7-e63b-4ef0-b1d0-74e622eac7ce' AND transferred_from_sale_id = v_old AND status = 'active';
  IF v_old IS NULL OR v_new IS NULL
     OR EXISTS (SELECT 1 FROM public.unit_amount_shifts WHERE from_sale_id = v_old OR to_sale_id = v_new)
     OR EXISTS (SELECT 1 FROM public.payments WHERE sale_id = v_new AND status <> 'cancelled') THEN RETURN; END IF;
  -- undo the down payment marked paid out of nothing, then carry
  UPDATE public.installments SET amount_paid = 0, status = 'pending', updated_at = now()
   WHERE sale_id = v_new AND installment_type = 'down_payment' AND status = 'paid';
  PERFORM public._transfer_carry_money('96d210e7-e63b-4ef0-b1d0-74e622eac7ce', v_old, v_new, DATE '2026-12-15', 'TRF-2026-0001');
END $gf176$;
