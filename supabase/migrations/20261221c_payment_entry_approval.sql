-- APPLIED 2026-12-21 as version 20261221121550 (Rashid: "yes push").
-- 20261221c: a payment Sharose enters waits for Naseer's approval before it becomes a receipt (Rashid, 21-Dec-2026:
-- "jo payment b sharose receive kare RMS mai us ki approval Naseer@awami ko aaye taakay receipt mai duplication na
-- aaye q k receipt site se b katti hai aur headoffice se b"). He chose "pehle approval, phir receipt".
--   * A login ticked module_permissions.payment_approval (Sharose) still uses Record Payment as before, but
--     record_payment_simple no longer writes a payment for her: it saves the entry in payment_entry_requests
--     (pending) and answers { pending: true }. No receipt number, no voucher, nothing on the client's balance.
--   * The owner / admin (Naseer; Rashid too) sees the waiting entries on Receipt Vouchers, each with the payments
--     already on that unit in the last 15 days and any other waiting entry on it, so a duplicate shows.
--     Approve = the payment is written exactly as Record Payment writes it (same voucher series, received by
--     Sharose); Reject needs a reason. Sharose sees her own entries and prints once approved.
--   * Only Record Payment is routed. Everyone else records as before; nothing existing changes.

CREATE TABLE IF NOT EXISTS public.payment_entry_requests (
  id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id      uuid NOT NULL REFERENCES public.companies(id) ON DELETE CASCADE,
  sale_id         uuid NOT NULL REFERENCES public.sales(id) ON DELETE CASCADE,
  client_id       uuid,
  project_id      uuid,
  amount          numeric NOT NULL CHECK (amount > 0),
  payment_date    date NOT NULL,
  payment_method  text NOT NULL,
  reference_no    text,
  bank_name       text,
  notes           text,
  cheque_date     date,
  bank_id         uuid,
  manual_number   text,
  status          text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending','approved','rejected')),
  requested_by    uuid NOT NULL REFERENCES public.app_users(id),
  requested_at    timestamptz NOT NULL DEFAULT now(),
  decided_by      uuid REFERENCES public.app_users(id),
  decided_at      timestamptz,
  decision_note   text,
  payment_id      uuid REFERENCES public.payments(id),
  created_at      timestamptz NOT NULL DEFAULT now(),
  updated_at      timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS payment_entry_requests_company_status ON public.payment_entry_requests (company_id, status, requested_at DESC);
CREATE INDEX IF NOT EXISTS payment_entry_requests_sale ON public.payment_entry_requests (sale_id);
COMMENT ON TABLE public.payment_entry_requests IS
  'Record Payment entries waiting for the owner/admin (20261221c). Read and decided only through the RPCs.';
-- new tables come with RLS off and full grants: close both; the RPCs below are the only way in
ALTER TABLE public.payment_entry_requests ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.payment_entry_requests FROM PUBLIC, anon, authenticated;
DROP TRIGGER IF EXISTS _trg_audit ON public.payment_entry_requests;
CREATE TRIGGER _trg_audit AFTER INSERT OR DELETE OR UPDATE ON public.payment_entry_requests
  FOR EACH ROW EXECUTE FUNCTION audit_trigger_function();

-- must this login's Record Payment wait for approval?
CREATE OR REPLACE FUNCTION public._rms_payment_needs_approval(p_user public.app_users)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  SELECT COALESCE(p_user.module_permissions ->> 'payment_approval', '') = 'true'
     AND NOT public._rms_is_admin(p_user);
$function$;
REVOKE ALL ON FUNCTION public._rms_payment_needs_approval(public.app_users) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.record_payment_simple(p_company_id uuid, p_sale_id uuid, p_amount numeric, p_payment_date date, p_payment_method text, p_reference_no text DEFAULT NULL::text, p_bank_name text DEFAULT NULL::text, p_notes text DEFAULT NULL::text, p_created_by uuid DEFAULT NULL::uuid, p_cheque_date date DEFAULT NULL::date, p_bank_id uuid DEFAULT NULL::uuid, p_manual_number text DEFAULT NULL::text)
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
           payment_method, reference_no, bank_name, notes, cheque_date, bank_id, manual_number, requested_by)
    VALUES (p_company_id, p_sale_id, v_client_id, v_project_id, p_amount, COALESCE(p_payment_date, CURRENT_DATE),
           p_payment_method, p_reference_no, p_bank_name, p_notes, p_cheque_date, p_bank_id, p_manual_number, v_me.id)
    RETURNING id INTO v_req;
    RETURN jsonb_build_object('success', true, 'pending', true, 'request_id', v_req);
  END IF;

  RETURN public._rms_insert_simple_payment(
    p_company_id, p_sale_id, v_client_id, v_project_id, p_amount,
    COALESCE(p_payment_date, CURRENT_DATE), p_payment_method, p_reference_no, p_bank_name,
    p_notes, COALESCE(p_created_by::text, v_me.id::text), p_cheque_date, p_bank_id,
    p_manual_number);
EXCEPTION WHEN OTHERS THEN
  RETURN jsonb_build_object('success', false, 'error', SQLERRM);
END;
$function$;

-- the waiting entries: owner/admin see the company's, a requester sees their own; pending first, then the
-- last 30 days decided. Each carries what helps spot a duplicate.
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
              'notes', r.notes, 'cheque_date', r.cheque_date, 'manual_number', r.manual_number,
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
$function$;
REVOKE ALL ON FUNCTION public.payment_requests_list(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.payment_requests_list(uuid) TO authenticated;

-- approve (the payment is written, received by the requester) or reject (reason needed): owner/admin only
CREATE OR REPLACE FUNCTION public.payment_request_decide(p_id uuid, p_approve boolean, p_note text DEFAULT NULL)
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
    v_r.cheque_date, v_r.bank_id, v_r.manual_number);
  IF NOT COALESCE((v_res->>'success')::boolean, false) THEN
    RAISE EXCEPTION 'payment not written: %', COALESCE(v_res->>'error', 'unknown');
  END IF;
  UPDATE public.payment_entry_requests SET status = 'approved', decided_by = v_me.id, decided_at = now(),
         decision_note = v_note, payment_id = (v_res->>'payment_id')::uuid, updated_at = now() WHERE id = p_id;
  RETURN v_res || jsonb_build_object('status', 'approved');
END;
$function$;
REVOKE ALL ON FUNCTION public.payment_request_decide(uuid, boolean, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.payment_request_decide(uuid, boolean, text) TO authenticated;

-- Sharose: her Record Payment waits for approval; nothing else on her login changes
SELECT public._rms_actor('Rashid', 'owner');
SELECT set_config('rms.audit_reason', 'Sharose Record Payment needs approval (Rashid, 21-Dec-2026)', true);
UPDATE public.app_users
   SET module_permissions = COALESCE(module_permissions, '{}'::jsonb) || '{"payment_approval": true}'::jsonb, updated_at = now()
 WHERE id = '0acfbd98-d948-4acc-bdcb-1a74dcc007d0' AND company_id = '96d210e7-e63b-4ef0-b1d0-74e622eac7ce';
