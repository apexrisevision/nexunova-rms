-- 20261215a: a unit transfer works again. Since 20260908i (sales_one_active_per_unit) a unit may carry only one
-- sale with status 'active', but _execute_unit_transfer_v2_core closed the old sale with is_active = false and
-- left its status at 'active', so inserting the new buyer's sale always failed:
--   transfer_apply_failed: duplicate key value violates unique constraint "sales_one_active_per_unit"
-- (first seen 15-Dec-2026 approving Naseer's transfer of Awami GF-176, SAL-2026-0018 -> Najeeb ullah).
-- The old sale now closes as status 'completed' (its life ended in a handover, not a cancellation, so it stays out of
-- the Cancelled Units ledger); is_active = false and closure_reason = 'transferred' as before. Only that line changes.
-- No transfer had gone through on a live tenant since the index (only two ZZTEST rows from July).
-- Requested by Rashid Manzoor (CFO), 15-Dec-2026.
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
      v_down_payment, v_down_payment, 'paid', 'BOOKING (Transfer)'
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
    'old_installments_voided', v_voided
  );
EXCEPTION WHEN OTHERS THEN
  RETURN jsonb_build_object('success', false, 'error', SQLERRM, 'sqlstate', SQLSTATE);
END;
$function$;
