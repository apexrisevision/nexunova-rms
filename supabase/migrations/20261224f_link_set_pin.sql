-- APPLIED 2026-12-24 as version 20261224080549 (Rashid: "yes")
-- 20261224f: Set new PIN from Rashid's Access list (Rashid, 24-Dec-2026: "reset pin pe mai
-- direct new PIN assign kar sakun ... bajaye dobara se saara process karnay k signup k").
-- The approver types a new 6-digit PIN for an approved account (or one whose PIN was reset).
-- The account is approved with the new PIN; every login it had ends, so the old PIN's
-- phones log in again with the new one. The approver tells the person the PIN.
-- Not done: the person setting a new PIN on their own after a reset; anyone who knew
-- their mobile number could do the same.
CREATE OR REPLACE FUNCTION public.link_access_set_pin(p_token text, p_account uuid, p_pin text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_l public.availability_links := public._link_by_token(p_token);
        v_me public.link_accounts; v_a public.link_accounts;
BEGIN
  IF v_l.id IS NULL THEN RETURN jsonb_build_object('success', false, 'error', 'not_available'); END IF;
  v_me := public._link_session_account(v_l.company_id);
  IF NOT public._link_is_approver(v_me) THEN RETURN jsonb_build_object('success', false, 'error', 'forbidden'); END IF;
  IF COALESCE(p_pin, '') !~ '^[0-9]{6}$' THEN
    RETURN jsonb_build_object('success', false, 'error', 'pin', 'message', 'Enter 6 digits.'); END IF;
  IF p_pin ~ '^(.)\1{5}$' OR p_pin IN ('123456', '654321', '012345', '123123') THEN
    RETURN jsonb_build_object('success', false, 'error', 'pin', 'message', 'That PIN is too easy to guess. Choose another.'); END IF;
  SELECT * INTO v_a FROM public.link_accounts WHERE id = p_account AND company_id = v_l.company_id FOR UPDATE;
  IF v_a.id IS NULL THEN RETURN jsonb_build_object('success', false, 'error', 'not_found'); END IF;
  IF v_a.id = v_me.id THEN
    RETURN jsonb_build_object('success', false, 'error', 'self', 'message', 'You cannot set your own PIN here.'); END IF;
  IF NOT (v_a.status = 'approved' OR (v_a.status = 'pending' AND v_a.password_hash IS NULL)) THEN
    RETURN jsonb_build_object('success', false, 'error', 'not_allowed', 'message', 'Approve this account first.'); END IF;

  UPDATE public.link_accounts
     SET password_hash = extensions.crypt(p_pin, extensions.gen_salt('bf', 10)),
         status = 'approved', failed_attempts = 0, locked_until = NULL,
         decided_by = v_me.id, decided_at = now(), updated_at = now()
   WHERE id = v_a.id;
  UPDATE public.link_sessions SET revoked_at = now(), revoked_why = 'new PIN'
   WHERE account_id = v_a.id AND revoked_at IS NULL;
  INSERT INTO public.link_access_log (account_id, link_id, action, by_account)
  VALUES (v_a.id, v_l.id, 'set_pin', v_me.id);
  RETURN jsonb_build_object('success', true, 'status', 'approved');
END $$;
REVOKE ALL ON FUNCTION public.link_access_set_pin(text, uuid, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.link_access_set_pin(text, uuid, text) TO anon, authenticated;
