-- APPLIED 2026-12-22 as version 20261222071119 (Rashid: "yes").
-- 20261222a: "Amount of" on the Receipt Voucher is chosen when the payment is recorded (Rashid, 22-Dec-2026:
-- Awami vouchers always said "Installment" because Record Payment saved every payment as 'regular';
-- he chose the dropdown). Record Payment asks Amount of: Installment (default) / Down Payment / Token /
-- Possession / Other, and the voucher prints it.
--   * record_payment_simple and _rms_insert_simple_payment take p_category (last, with a default), so every
--     other caller (Sale Approval, PDC clearing, approvals) writes 'regular' exactly as before.
--   * A payment waiting for approval (20261221c) keeps its choice and is written with it on approval.
--   * Only a label: payment_category drives no money rule except 'adjustment', which is not offered here.
--   * Existing receipts are not touched (all 'regular', printed "Installment").

ALTER TABLE public.payment_entry_requests ADD COLUMN IF NOT EXISTS payment_category text;

-- a new trailing parameter = a new signature: drop the old ones so no call is ambiguous
DROP FUNCTION public._rms_insert_simple_payment(uuid,uuid,uuid,uuid,numeric,date,text,text,text,text,text,date,uuid,text);
DROP FUNCTION public.record_payment_simple(uuid,uuid,numeric,date,text,text,text,text,uuid,date,uuid,text);

CREATE OR REPLACE FUNCTION public._rms_insert_simple_payment(p_company_id uuid, p_sale_id uuid, p_client_id uuid, p_project_id uuid, p_amount numeric, p_payment_date date, p_method text, p_reference_no text, p_bank_name text, p_notes text, p_created_by text, p_cheque_date date, p_bank_id uuid, p_manual_number text DEFAULT NULL::text, p_category text DEFAULT 'regular'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_ym text := TO_CHAR(CURRENT_DATE, 'YYMM');
  v_seq integer; v_pay_code text;
  v_fy_start integer; v_fy_label text; v_prv_seq integer; v_voucher_code text;
  v_pay_id uuid;
BEGIN
  SELECT COALESCE(MAX(CAST(REGEXP_REPLACE(payment_code, '^PAY-[0-9]+-0*', '') AS INTEGER)), 0) + 1
  INTO v_seq FROM public.payments
  WHERE company_id = p_company_id AND payment_code LIKE 'PAY-' || v_ym || '-%';
  v_pay_code := 'PAY-' || v_ym || '-' || LPAD(v_seq::text, 4, '0');

  IF EXTRACT(MONTH FROM CURRENT_DATE)::int >= 7 THEN v_fy_start := EXTRACT(YEAR FROM CURRENT_DATE)::int;
  ELSE v_fy_start := EXTRACT(YEAR FROM CURRENT_DATE)::int - 1; END IF;
  v_fy_label := RIGHT(v_fy_start::text, 2) || RIGHT((v_fy_start + 1)::text, 2);
  INSERT INTO public.voucher_sequences (company_id, prefix, year, seq)
  VALUES (p_company_id, 'PRV', v_fy_label, 1)
  ON CONFLICT (company_id, prefix, year) DO UPDATE SET seq = voucher_sequences.seq + 1
  RETURNING seq INTO v_prv_seq;
  v_voucher_code := 'PRV-' || v_fy_label || '-' || LPAD(v_prv_seq::text, 5, '0');

  INSERT INTO public.payments (
    company_id, payment_code, voucher_code, sale_id, installment_id, client_id, project_id,
    amount, payment_date, payment_method, reference_no, bank_name, notes, status, created_by,
    cheque_date, bank_id, payment_category, manual_number
  ) VALUES (
    p_company_id, v_pay_code, v_voucher_code, p_sale_id, NULL, p_client_id, p_project_id,
    p_amount, p_payment_date, p_method,
    NULLIF(TRIM(COALESCE(p_reference_no,'')),''), NULLIF(TRIM(COALESCE(p_bank_name,'')),''),
    NULLIF(TRIM(COALESCE(p_notes,'')),''), 'received', p_created_by,
    p_cheque_date, p_bank_id, COALESCE(NULLIF(btrim(p_category), ''), 'regular'),  -- 20261222a: "Amount of"
    NULLIF(TRIM(COALESCE(p_manual_number,'')),'')
  ) RETURNING id INTO v_pay_id;

  PERFORM public._rms_credit_installments_fifo(p_company_id, p_sale_id, p_amount);

  RETURN jsonb_build_object('success', true, 'payment_id', v_pay_id,
                            'payment_code', v_pay_code, 'voucher_code', v_voucher_code);
END;
$function$
;
REVOKE ALL ON FUNCTION public._rms_insert_simple_payment(uuid,uuid,uuid,uuid,numeric,date,text,text,text,text,text,date,uuid,text,text) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.record_payment_simple(p_company_id uuid, p_sale_id uuid, p_amount numeric, p_payment_date date, p_payment_method text, p_reference_no text DEFAULT NULL::text, p_bank_name text DEFAULT NULL::text, p_notes text DEFAULT NULL::text, p_created_by uuid DEFAULT NULL::uuid, p_cheque_date date DEFAULT NULL::date, p_bank_id uuid DEFAULT NULL::uuid, p_manual_number text DEFAULT NULL::text, p_category text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_me public.app_users := public._rms_caller();
  v_client_id uuid; v_project_id uuid;
  v_req uuid;
BEGIN
  IF v_me.id IS NULL THEN RETURN jsonb_build_object('success', false, 'error', 'auth_required'); END IF;
  IF NOT COALESCE(v_me.is_super_admin, false) AND v_me.company_id IS DISTINCT FROM p_company_id THEN
    RETURN jsonb_build_object('success', false, 'error', 'wrong_tenant');
  END IF;
  IF p_amount IS NULL OR p_amount <= 0 THEN
    RETURN jsonb_build_object('success', false, 'error', 'amount_must_be_positive');
  END IF;
  IF p_payment_method IS NULL OR p_payment_method NOT IN
       ('cash','cheque','bank_transfer','online','other','adjustment') THEN
    RETURN jsonb_build_object('success', false, 'error', 'invalid_payment_method');
  END IF;

  -- 20261222a: "Amount of" on the voucher (Down Payment / Installment / Token / Possession / Other)
  IF p_category IS NOT NULL AND p_category NOT IN ('regular','down_payment','token','possession','other') THEN
    RETURN jsonb_build_object('success', false, 'error', 'invalid_category');
  END IF;

  SELECT client_id, project_id INTO v_client_id, v_project_id
  FROM public.sales WHERE id = p_sale_id AND company_id = p_company_id;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('success', false, 'error', 'sale_not_found');
  END IF;

  IF NOT public._rms_is_admin(v_me) THEN
    IF v_me.role = 'manager' THEN
      RETURN jsonb_build_object('success', false, 'error', 'forbidden', 'message', 'Managers have read-only access.');
    END IF;
    IF v_project_id IS NULL OR NOT EXISTS (
        SELECT 1 FROM public.user_project_assignments
        WHERE user_id = v_me.id AND company_id = p_company_id AND project_id = v_project_id AND is_active) THEN
      RETURN jsonb_build_object('success', false, 'error', 'project_not_assigned');
    END IF;
  END IF;

  -- 20261221c: this login's entry waits for the owner/admin; no payment, no voucher number yet
  IF public._rms_payment_needs_approval(v_me) THEN
    PERFORM public._rms_actor(v_me.full_name, v_me.role);
    PERFORM set_config('rms.audit_reason', 'Record Payment sent for approval', true);
    INSERT INTO public.payment_entry_requests (company_id, sale_id, client_id, project_id, amount, payment_date,
           payment_method, reference_no, bank_name, notes, cheque_date, bank_id, manual_number, requested_by, payment_category)
    VALUES (p_company_id, p_sale_id, v_client_id, v_project_id, p_amount, COALESCE(p_payment_date, CURRENT_DATE),
           p_payment_method, p_reference_no, p_bank_name, p_notes, p_cheque_date, p_bank_id, p_manual_number, v_me.id, p_category)
    RETURNING id INTO v_req;
    RETURN jsonb_build_object('success', true, 'pending', true, 'request_id', v_req);
  END IF;

  RETURN public._rms_insert_simple_payment(
    p_company_id, p_sale_id, v_client_id, v_project_id, p_amount,
    COALESCE(p_payment_date, CURRENT_DATE), p_payment_method, p_reference_no, p_bank_name,
    p_notes, COALESCE(p_created_by::text, v_me.id::text), p_cheque_date, p_bank_id,
    p_manual_number, COALESCE(p_category, 'regular'));
EXCEPTION WHEN OTHERS THEN
  RETURN jsonb_build_object('success', false, 'error', SQLERRM);
END;
$function$
;
REVOKE ALL ON FUNCTION public.record_payment_simple(uuid,uuid,numeric,date,text,text,text,text,uuid,date,uuid,text,text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.record_payment_simple(uuid,uuid,numeric,date,text,text,text,text,uuid,date,uuid,text,text) TO authenticated;

CREATE OR REPLACE FUNCTION public.payment_request_decide(p_id uuid, p_approve boolean, p_note text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_me  public.app_users := public._rms_caller();
  v_r   public.payment_entry_requests%ROWTYPE;
  v_res jsonb;
  v_note text := NULLIF(btrim(COALESCE(p_note, '')), '');
BEGIN
  SELECT * INTO v_r FROM public.payment_entry_requests WHERE id = p_id FOR UPDATE;
  IF NOT FOUND THEN RETURN jsonb_build_object('success', false, 'error', 'not_found'); END IF;
  IF v_me.id IS NULL OR v_me.company_id IS DISTINCT FROM v_r.company_id OR NOT public._rms_is_admin(v_me) THEN
    RETURN jsonb_build_object('success', false, 'error', 'not_allowed', 'message', 'Only the owner or an admin can decide.');
  END IF;
  IF v_r.status <> 'pending' THEN
    RETURN jsonb_build_object('success', false, 'error', 'already_decided', 'message', 'This entry was already ' || v_r.status || '.');
  END IF;
  PERFORM public._rms_actor(v_me.full_name, v_me.role);
  IF NOT COALESCE(p_approve, false) THEN
    IF v_note IS NULL OR length(v_note) < 5 THEN
      RETURN jsonb_build_object('success', false, 'error', 'reason_required', 'message', 'Write why it is rejected (at least 5 letters).');
    END IF;
    PERFORM set_config('rms.audit_reason', 'Payment entry rejected: ' || v_note, true);
    UPDATE public.payment_entry_requests SET status = 'rejected', decided_by = v_me.id, decided_at = now(),
           decision_note = v_note, updated_at = now() WHERE id = p_id;
    RETURN jsonb_build_object('success', true, 'status', 'rejected');
  END IF;
  PERFORM set_config('rms.audit_reason', 'Payment entry approved' || COALESCE(': ' || v_note, ''), true);
  v_res := public._rms_insert_simple_payment(
    v_r.company_id, v_r.sale_id, v_r.client_id, v_r.project_id, v_r.amount, v_r.payment_date,
    v_r.payment_method, v_r.reference_no, v_r.bank_name, v_r.notes, v_r.requested_by::text,
    v_r.cheque_date, v_r.bank_id, v_r.manual_number, COALESCE(v_r.payment_category, 'regular'));
  IF NOT COALESCE((v_res->>'success')::boolean, false) THEN
    RAISE EXCEPTION 'payment not written: %', COALESCE(v_res->>'error', 'unknown');
  END IF;
  UPDATE public.payment_entry_requests SET status = 'approved', decided_by = v_me.id, decided_at = now(),
         decision_note = v_note, payment_id = (v_res->>'payment_id')::uuid, updated_at = now() WHERE id = p_id;
  RETURN v_res || jsonb_build_object('status', 'approved');
END;
$function$
;

CREATE OR REPLACE FUNCTION public.payment_requests_list(p_company_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_me    public.app_users := public._rms_caller();
  v_admin boolean;
BEGIN
  IF v_me.id IS NULL OR v_me.company_id IS DISTINCT FROM p_company_id THEN
    RETURN jsonb_build_object('success', false, 'error', 'not_allowed');
  END IF;
  v_admin := public._rms_is_admin(v_me);
  RETURN jsonb_build_object('success', true, 'approver', v_admin, 'rows', COALESCE((
    SELECT jsonb_agg(j ORDER BY (j->>'status') <> 'pending', j->>'requested_at' DESC)
      FROM (SELECT jsonb_build_object(
              'id', r.id, 'status', r.status, 'amount', r.amount, 'payment_date', r.payment_date,
              'payment_method', r.payment_method, 'reference_no', r.reference_no, 'bank_name', r.bank_name,
              'notes', r.notes, 'payment_category', r.payment_category, 'cheque_date', r.cheque_date, 'manual_number', r.manual_number,
              'requested_at', r.requested_at, 'requested_by_name', rq.full_name,
              'decided_at', r.decided_at, 'decided_by_name', dc.full_name, 'decision_note', r.decision_note,
              'payment_id', r.payment_id, 'voucher_code', p.voucher_code,
              'sale_number', s.sale_number, 'unit_no', u.unit_no, 'client_name', c.full_name,
              'recent', COALESCE((SELECT jsonb_agg(jsonb_build_object('voucher_code', x.voucher_code, 'amount', x.amount,
                                   'payment_date', x.payment_date, 'payment_method', x.payment_method,
                                   'manual_number', x.manual_number, 'reference_no', x.reference_no,
                                   'by', (SELECT a.full_name FROM public.app_users a WHERE a.id::text = x.created_by))
                                   ORDER BY x.payment_date DESC)
                                   FROM public.payments x
                                  WHERE x.sale_id = r.sale_id AND x.company_id = r.company_id
                                    AND x.status <> 'cancelled' AND x.id IS DISTINCT FROM r.payment_id
                                    AND x.payment_date >= r.payment_date - 15), '[]'::jsonb),
              'other_waiting', (SELECT count(*) FROM public.payment_entry_requests o
                                 WHERE o.sale_id = r.sale_id AND o.status = 'pending' AND o.id <> r.id)) j
              FROM public.payment_entry_requests r
              JOIN public.app_users rq ON rq.id = r.requested_by
              LEFT JOIN public.app_users dc ON dc.id = r.decided_by
              LEFT JOIN public.payments p ON p.id = r.payment_id
              LEFT JOIN public.sales s ON s.id = r.sale_id
              LEFT JOIN public.units u ON u.id = s.unit_id
              LEFT JOIN public.clients c ON c.id = COALESCE(r.client_id, s.client_id)
             WHERE r.company_id = p_company_id
               AND (v_admin OR r.requested_by = v_me.id)
               AND (r.status = 'pending' OR r.decided_at >= now() - interval '30 days')) t), '[]'::jsonb));
END;
$function$
;
