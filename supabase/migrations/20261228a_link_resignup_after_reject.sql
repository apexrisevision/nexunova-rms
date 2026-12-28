-- 20261228a: a REJECTED link sign-up can sign up again.
-- Rashid, 28-Dec-2026: "jab reject karun to wo user apni mistake ko theek kar ke
-- re sign up kar sakay taakay mere pass dobara request aaye again".
--
-- Before: link_signup refused any mobile that already had a PIN ("already signed
-- up. Log in instead") and link_login refused a rejected account ("cannot log in").
-- A rejected person was stuck for good.
--
-- Now:
--   * rejected  -> Sign up again with corrected name / CNIC / a new PIN. The same
--                  row goes back to 'pending' and lands in Rashid's Access list as a
--                  new request (he can Approve or Reject again). Every re-sign-up is
--                  written to link_access_log as 'signup'.
--   * blocked   -> unchanged: cannot sign up, cannot log in.
--   * approved / pending with a PIN -> unchanged: "already signed up. Log in instead."
--   * link_login on a rejected account with the right PIN now says to sign up again.
-- Nothing else in either function changes.

CREATE OR REPLACE FUNCTION public.link_signup(p_token text, p_name text, p_phone text, p_cnic text, p_pin text,
                                              p_device text DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_l public.availability_links := public._link_by_token(p_token);
        v_name text := regexp_replace(btrim(COALESCE(p_name, '')), '\s+', ' ', 'g');
        v_ph text := public._normalize_pk_mobile(p_phone);
        v_cd text := regexp_replace(COALESCE(p_cnic, ''), '[^0-9]', '', 'g');
        v_a public.link_accounts; v_hour int; v_tok text;
BEGIN
  IF v_l.id IS NULL OR v_l.login_mode = 'off' THEN
    RETURN jsonb_build_object('success', false, 'error', 'not_available'); END IF;
  IF length(v_name) < 3 THEN
    RETURN jsonb_build_object('success', false, 'error', 'name', 'message', 'Enter your full name.'); END IF;
  IF v_ph IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'phone', 'message', 'Enter your 11-digit mobile, e.g. 03001234567.'); END IF;
  IF length(v_cd) <> 13 THEN
    RETURN jsonb_build_object('success', false, 'error', 'cnic', 'message', 'Enter your 13-digit CNIC.'); END IF;
  IF COALESCE(p_pin, '') !~ '^[0-9]{6}$' THEN
    RETURN jsonb_build_object('success', false, 'error', 'pin', 'message', 'Choose a 6-digit PIN.'); END IF;
  IF p_pin ~ '^(.)\1{5}$' OR p_pin IN ('123456', '654321', '012345', '123123') THEN
    RETURN jsonb_build_object('success', false, 'error', 'pin', 'message', 'That PIN is too easy to guess. Choose another.'); END IF;

  SELECT count(*) INTO v_hour FROM public.link_access_log
   WHERE link_id = v_l.id AND action = 'signup' AND at > now() - interval '1 hour';
  IF v_hour >= 30 THEN
    RETURN jsonb_build_object('success', false, 'error', 'busy', 'message', 'Too many sign-ups right now. Try again in an hour.'); END IF;

  SELECT * INTO v_a FROM public.link_accounts WHERE company_id = v_l.company_id AND phone = v_ph FOR UPDATE;
  IF v_a.status = 'blocked' THEN
    RETURN jsonb_build_object('success', false, 'error', 'taken',
      'message', 'This mobile cannot sign up. Contact the office.'); END IF;
  IF v_a.id IS NOT NULL AND v_a.password_hash IS NOT NULL AND v_a.status <> 'rejected' THEN
    RETURN jsonb_build_object('success', false, 'error', 'taken',
      'message', 'This mobile is already signed up. Log in instead.'); END IF;

  IF v_a.id IS NULL THEN
    INSERT INTO public.link_accounts (company_id, full_name, phone, cnic, password_hash, signup_link_id)
    VALUES (v_l.company_id, v_name, v_ph,
            substr(v_cd, 1, 5) || '-' || substr(v_cd, 6, 7) || '-' || substr(v_cd, 13, 1),
            extensions.crypt(p_pin, extensions.gen_salt('bf', 10)), v_l.id)
    RETURNING * INTO v_a;
  ELSE
    -- after a PIN reset, or after a rejection: corrected details, a new PIN, and approval again
    UPDATE public.link_accounts SET full_name = v_name,
           cnic = substr(v_cd, 1, 5) || '-' || substr(v_cd, 6, 7) || '-' || substr(v_cd, 13, 1),
           password_hash = extensions.crypt(p_pin, extensions.gen_salt('bf', 10)),
           status = 'pending', decided_by = NULL, decided_at = NULL,
           failed_attempts = 0, locked_until = NULL, updated_at = now()
     WHERE id = v_a.id;
  END IF;
  INSERT INTO public.link_access_log (account_id, link_id, action) VALUES (v_a.id, v_l.id, 'signup');
  -- this phone is signed in from now; it opens nothing until the account is approved
  v_tok := public._link_new_session(v_a.id, v_l.id, p_device);
  RETURN jsonb_build_object('success', true, 'status', 'pending', 'session', v_tok);
END $$;

CREATE OR REPLACE FUNCTION public.link_login(p_token text, p_phone text, p_pin text, p_device text DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_l public.availability_links := public._link_by_token(p_token);
        v_ph text := public._normalize_pk_mobile(p_phone);
        v_a public.link_accounts; v_bad int; v_tok text;
BEGIN
  IF v_l.id IS NULL OR v_l.login_mode = 'off' THEN
    RETURN jsonb_build_object('success', false, 'error', 'not_available'); END IF;
  SELECT count(*) INTO v_bad FROM public.link_access_log
   WHERE link_id = v_l.id AND action = 'login_failed' AND at > now() - interval '10 minutes';
  IF v_bad >= 60 THEN
    RETURN jsonb_build_object('success', false, 'error', 'busy', 'message', 'Too many tries. Wait a few minutes.'); END IF;

  SELECT * INTO v_a FROM public.link_accounts WHERE company_id = v_l.company_id AND phone = v_ph FOR UPDATE;
  IF v_a.id IS NOT NULL AND v_a.locked_until > now() THEN
    RETURN jsonb_build_object('success', false, 'error', 'locked',
      'message', 'Too many wrong PINs. Try again after ' ||
                 to_char(v_a.locked_until AT TIME ZONE 'Asia/Karachi', 'HH12:MI AM') || '.'); END IF;
  IF v_a.id IS NULL OR v_a.password_hash IS NULL
     OR v_a.password_hash <> extensions.crypt(COALESCE(p_pin, ''), v_a.password_hash) THEN
    INSERT INTO public.link_access_log (account_id, link_id, action) VALUES (v_a.id, v_l.id, 'login_failed');
    IF v_a.id IS NOT NULL AND v_a.password_hash IS NOT NULL THEN
      UPDATE public.link_accounts SET failed_attempts = failed_attempts + 1,
             locked_until = CASE WHEN failed_attempts + 1 >= 5 THEN now() + interval '15 minutes' END,
             updated_at = now()
       WHERE id = v_a.id;
    END IF;
    RETURN jsonb_build_object('success', false, 'error', 'wrong', 'message', 'Wrong mobile number or PIN.');
  END IF;
  IF v_a.status = 'rejected' THEN
    RETURN jsonb_build_object('success', false, 'error', 'rejected',
      'message', 'Your sign-up was not approved. Tap Sign up and send it again with the correct details.'); END IF;
  IF v_a.status NOT IN ('approved', 'pending') THEN
    RETURN jsonb_build_object('success', false, 'error', 'blocked',
      'message', 'This account cannot log in. Contact the office.'); END IF;

  -- pending: signed in, waiting screen until approved
  v_tok := public._link_new_session(v_a.id, v_l.id, p_device);
  INSERT INTO public.link_access_log (account_id, link_id, action) VALUES (v_a.id, v_l.id, 'login');
  RETURN jsonb_build_object('success', true, 'session', v_tok, 'status', v_a.status, 'name', v_a.full_name);
END $$;

REVOKE ALL ON FUNCTION public.link_signup(text, text, text, text, text, text),
  public.link_login(text, text, text, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.link_signup(text, text, text, text, text, text),
  public.link_login(text, text, text, text) TO anon, authenticated;
