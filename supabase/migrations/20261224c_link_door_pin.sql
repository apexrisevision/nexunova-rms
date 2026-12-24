-- APPLIED 2026-12-24 as version 20261224072345 (Rashid: "yes")
-- 20261224c: the link's door, as Rashid asked for it (24-Dec-2026)
--   "beautiful login page, mobile number and pin, once login 1 month tak signout na ho";
--   "keep reservation link signup and login completely separate" from the CRM;
--   "keep everything as it is ... just we need a door to login".
--
-- Changes to 20261224a:
--   * PIN (6 digits) instead of a password. Kept in link_accounts.password_hash (bcrypt).
--     No account exists yet, so nothing is converted.
--   * No CRM path: link_login_crm is DROPPED. A CRM login or PIN never opens the link.
--   * The approver is a link account marked is_approver (Rashid's, set separately once
--     he has signed up); ZZTEST stays for the test suite.
--   * Sign-up signs that phone in at once. The sign-in opens nothing until Rashid
--     approves; then the building opens on that phone with no second login.
--   * 30 days from the LAST visit: every visit pushes the expiry forward.
--   * Inside unchanged: the request again goes in the typed name and mobile, exactly
--     as before (20261224a's override in submit_availability_request is taken out).

ALTER TABLE public.link_accounts ADD COLUMN IF NOT EXISTS is_approver boolean NOT NULL DEFAULT false;

DROP FUNCTION IF EXISTS public.link_login_crm(text, text, text);

CREATE OR REPLACE FUNCTION public._link_is_approver(a public.link_accounts)
RETURNS boolean LANGUAGE sql STABLE SET search_path = public AS $$
  -- COALESCE: a NULL here would pass "IF NOT approver" in the callers
  SELECT COALESCE(a.id IS NOT NULL AND a.status = 'approved' AND (
         a.is_approver
      OR a.company_id = 'a2915ce7-c01c-463b-ba50-b144b2240337'::uuid), false);  -- ZZTEST internal
$$;

-- the session on this request, whatever the account's status (for the waiting screen)
CREATE OR REPLACE FUNCTION public._link_header_any(p_company uuid)
RETURNS public.link_accounts LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
DECLARE v_tok text := public._link_header_session(); v_a public.link_accounts;
BEGIN
  IF v_tok IS NULL OR p_company IS NULL THEN RETURN v_a; END IF;
  SELECT a.* INTO v_a
    FROM public.link_sessions s JOIN public.link_accounts a ON a.id = s.account_id
   WHERE s.token_hash = public._availability_token_hash(v_tok)
     AND s.revoked_at IS NULL AND s.expires_at > now()
     AND a.company_id = p_company
   LIMIT 1;
  RETURN v_a;
END $$;
REVOKE ALL ON FUNCTION public._link_header_any(uuid) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.link_auth_state(p_token text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_l public.availability_links := public._link_by_token(p_token);
        v_a public.link_accounts; v_any public.link_accounts; v_pend int := 0; v_co text;
BEGIN
  IF v_l.id IS NULL THEN RETURN jsonb_build_object('success', false, 'error', 'not_available'); END IF;
  v_any := public._link_header_any(v_l.company_id);
  IF v_any.id IS NOT NULL THEN
    -- 30 days from the last visit
    UPDATE public.link_sessions SET last_seen_at = now(), expires_at = now() + interval '30 days'
     WHERE token_hash = public._availability_token_hash(public._link_header_session());
  END IF;
  v_a := public._link_session_account(v_l.company_id);
  IF public._link_is_approver(v_a) THEN
    SELECT count(*) INTO v_pend FROM public.link_accounts
     WHERE company_id = v_l.company_id AND status = 'pending' AND password_hash IS NOT NULL;
  END IF;
  SELECT p.project_name INTO v_co FROM public.projects p WHERE p.id = v_l.project_id;
  RETURN jsonb_build_object('success', true, 'mode', v_l.login_mode, 'company', v_co,
    'signed_in', v_a.id IS NOT NULL,
    'status', v_any.status,                 -- pending while waiting for approval
    'name', v_any.full_name, 'phone', v_any.phone, 'since', v_any.created_at,
    'approver', public._link_is_approver(v_a), 'pending', v_pend);
END $$;

DROP FUNCTION IF EXISTS public.link_signup(text, text, text, text, text);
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
  IF v_a.id IS NOT NULL AND v_a.password_hash IS NOT NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'taken',
      'message', 'This mobile is already signed up. Log in instead.'); END IF;
  IF v_a.status IN ('blocked', 'rejected') THEN
    RETURN jsonb_build_object('success', false, 'error', 'taken',
      'message', 'This mobile cannot sign up. Contact the office.'); END IF;

  IF v_a.id IS NULL THEN
    INSERT INTO public.link_accounts (company_id, full_name, phone, cnic, password_hash, signup_link_id)
    VALUES (v_l.company_id, v_name, v_ph,
            substr(v_cd, 1, 5) || '-' || substr(v_cd, 6, 7) || '-' || substr(v_cd, 13, 1),
            extensions.crypt(p_pin, extensions.gen_salt('bf', 10)), v_l.id)
    RETURNING * INTO v_a;
  ELSE
    -- after a PIN reset by Rashid: a new PIN, and his approval again
    UPDATE public.link_accounts SET full_name = v_name,
           cnic = substr(v_cd, 1, 5) || '-' || substr(v_cd, 6, 7) || '-' || substr(v_cd, 13, 1),
           password_hash = extensions.crypt(p_pin, extensions.gen_salt('bf', 10)),
           status = 'pending', decided_by = NULL, decided_at = NULL, updated_at = now()
     WHERE id = v_a.id;
  END IF;
  INSERT INTO public.link_access_log (account_id, link_id, action) VALUES (v_a.id, v_l.id, 'signup');
  -- this phone is signed in from now; it opens nothing until the account is approved
  v_tok := public._link_new_session(v_a.id, v_l.id, p_device);
  RETURN jsonb_build_object('success', true, 'status', 'pending', 'session', v_tok);
END $$;

DROP FUNCTION IF EXISTS public.link_login(text, text, text, text);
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
  IF v_a.status NOT IN ('approved', 'pending') THEN
    RETURN jsonb_build_object('success', false, 'error', 'blocked',
      'message', 'This account cannot log in. Contact the office.'); END IF;

  -- pending: signed in, waiting screen until approved
  v_tok := public._link_new_session(v_a.id, v_l.id, p_device);
  INSERT INTO public.link_access_log (account_id, link_id, action) VALUES (v_a.id, v_l.id, 'login');
  RETURN jsonb_build_object('success', true, 'session', v_tok, 'status', v_a.status, 'name', v_a.full_name);
END $$;

-- logout also ends a pending sign-in
CREATE OR REPLACE FUNCTION public.link_logout()
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_n int;
BEGIN
  UPDATE public.link_sessions SET revoked_at = now(), revoked_why = 'signed out'
   WHERE token_hash = public._availability_token_hash(COALESCE(public._link_header_session(), '-'))
     AND revoked_at IS NULL;
  GET DIAGNOSTICS v_n = ROW_COUNT;
  RETURN jsonb_build_object('success', true, 'ended', v_n);
END $$;

-- the list no longer has CRM rows; it shows who is an approver
CREATE OR REPLACE FUNCTION public.link_access_list(p_token text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_l public.availability_links := public._link_by_token(p_token); v_me public.link_accounts;
BEGIN
  IF v_l.id IS NULL THEN RETURN jsonb_build_object('success', false, 'error', 'not_available'); END IF;
  v_me := public._link_session_account(v_l.company_id);
  IF NOT public._link_is_approver(v_me) THEN RETURN jsonb_build_object('success', false, 'error', 'forbidden'); END IF;
  RETURN jsonb_build_object('success', true, 'rows', COALESCE((
    SELECT jsonb_agg(jsonb_build_object(
             'id', a.id, 'name', a.full_name, 'phone', a.phone, 'cnic', a.cnic,
             'status', a.status, 'approver', a.is_approver, 'me', a.id = v_me.id,
             'created_at', a.created_at, 'decided_at', a.decided_at,
             'decided_by', (SELECT full_name FROM public.link_accounts d WHERE d.id = a.decided_by),
             'note', a.decision_note, 'last_login_at', a.last_login_at,
             'devices', (SELECT count(*) FROM public.link_sessions s
                          WHERE s.account_id = a.id AND s.revoked_at IS NULL AND s.expires_at > now()),
             'has_pin', a.password_hash IS NOT NULL)
           ORDER BY (a.status = 'pending') DESC, a.created_at DESC)
      FROM public.link_accounts a WHERE a.company_id = v_l.company_id), '[]'::jsonb));
END $$;

-- decided_by now records the approving LINK account (not a CRM user)
ALTER TABLE public.link_accounts DROP CONSTRAINT IF EXISTS link_accounts_decided_by_fkey;
ALTER TABLE public.link_accounts ADD CONSTRAINT link_accounts_decided_by_fkey
  FOREIGN KEY (decided_by) REFERENCES public.link_accounts(id);
ALTER TABLE public.link_access_log RENAME COLUMN by_sales_user TO by_account;

CREATE OR REPLACE FUNCTION public.link_access_decide(p_token text, p_account uuid, p_action text, p_note text DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_l public.availability_links := public._link_by_token(p_token);
        v_me public.link_accounts; v_a public.link_accounts; v_new text;
        v_note text := NULLIF(btrim(COALESCE(p_note, '')), '');
BEGIN
  IF v_l.id IS NULL THEN RETURN jsonb_build_object('success', false, 'error', 'not_available'); END IF;
  v_me := public._link_session_account(v_l.company_id);
  IF NOT public._link_is_approver(v_me) THEN RETURN jsonb_build_object('success', false, 'error', 'forbidden'); END IF;
  SELECT * INTO v_a FROM public.link_accounts WHERE id = p_account AND company_id = v_l.company_id FOR UPDATE;
  IF v_a.id IS NULL THEN RETURN jsonb_build_object('success', false, 'error', 'not_found'); END IF;
  IF v_a.id = v_me.id AND p_action IN ('reject', 'block', 'reset') THEN
    RETURN jsonb_build_object('success', false, 'error', 'self', 'message', 'You cannot do this to your own login.'); END IF;

  v_new := CASE p_action
             WHEN 'approve' THEN CASE WHEN v_a.status = 'pending' AND v_a.password_hash IS NOT NULL THEN 'approved' END
             WHEN 'reject'  THEN CASE WHEN v_a.status = 'pending' THEN 'rejected' END
             WHEN 'block'   THEN CASE WHEN v_a.status IN ('approved', 'pending') THEN 'blocked' END
             WHEN 'unblock' THEN CASE WHEN v_a.status IN ('blocked', 'rejected') AND v_a.password_hash IS NOT NULL THEN 'approved' END
             WHEN 'reset'   THEN CASE WHEN v_a.status = 'approved' THEN 'pending' END
           END;
  IF v_new IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'not_allowed', 'message', 'That cannot be done to this account now.'); END IF;

  UPDATE public.link_accounts SET status = v_new,
         password_hash = CASE WHEN p_action = 'reset' THEN NULL ELSE password_hash END,
         failed_attempts = 0, locked_until = NULL,
         decided_by = v_me.id, decided_at = now(),
         decision_note = COALESCE(v_note, decision_note), updated_at = now()
   WHERE id = v_a.id;
  IF v_new NOT IN ('approved') AND p_action <> 'approve' THEN
    UPDATE public.link_sessions SET revoked_at = now(), revoked_why = p_action
     WHERE account_id = v_a.id AND revoked_at IS NULL;
  END IF;
  INSERT INTO public.link_access_log (account_id, link_id, action, by_account, note)
  VALUES (v_a.id, v_l.id, p_action, v_me.id, v_note);
  RETURN jsonb_build_object('success', true, 'status', v_new);
END $$;

REVOKE ALL ON FUNCTION public.link_signup(text, text, text, text, text, text),
  public.link_login(text, text, text, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.link_signup(text, text, text, text, text, text),
  public.link_login(text, text, text, text) TO anon, authenticated;

-- inside unchanged: take 20261224a's name override back out of submit_availability_request
DO $$
DECLARE
  v_add constant text := '
  DECLARE v_la public.link_accounts := public._link_session_account(v_link.company_id);   -- 20261224a
  BEGIN
    IF v_la.id IS NOT NULL THEN
      p_name := v_la.full_name; p_phone := v_la.phone;
      PERFORM public._rms_actor(v_la.full_name, ''link'');
    END IF;
  END;';
  v_def text;
BEGIN
  v_def := pg_get_functiondef('public.submit_availability_request(text,text,integer,text,uuid,text)'::regprocedure);
  IF position(v_add IN v_def) = 0 THEN
    IF position('v_la public.link_accounts' IN v_def) > 0 THEN RAISE EXCEPTION 'override block not found verbatim'; END IF;
    RETURN;
  END IF;
  EXECUTE replace(v_def, v_add, '');
END $$;
