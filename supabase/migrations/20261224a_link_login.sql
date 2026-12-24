-- APPLIED 2026-12-24 as version 20261224065922 (Rashid: "yes")
-- 20261224a: sign-in on the availability link (/a/<token>)
-- Rashid, 24-Dec-2026: the Awami link has spread too far; anyone who has it can
-- see every unit and send a Reserve / V.Hold / Sold request. Keep the SAME link
-- (it is built into the desktop app) and put a sign-in on it. Sign-up needs
-- Rashid's approval (only Rashid); CNIC is compulsory; approved users see
-- status and prices as today.
--
-- How it works
--   * availability_links.login_mode: 'off' (today, unchanged) | 'signup' (page
--     open as today, sign-up/sign-in offered) | 'required' (nothing without an
--     approved sign-in). Every link starts 'off'; nothing changes on any link
--     until its mode is set.
--   * The page sends the sign-in as the header x-link-session. Every function
--     that opens a link by its token (22 of them: the page, requests, the
--     Directors' Room, the Recovery List, the SAF room, link payments) now
--     also asks _link_session_ok(link). With 'required' and no approved
--     session the link answers exactly like a withdrawn one.
--   * CRM members of the link's company (active, not blocked) sign in with
--     their CRM mobile + PIN and need no approval: they already hold a CRM
--     login. Everyone else signs up and waits for Rashid.
--   * A signed-in request carries the account's name and mobile, not typed ones.
--   * Passwords: bcrypt (pgcrypto). 5 wrong = 15 minutes locked. At most 2
--     devices per account (a third sign-in ends the oldest). Sign-ins last 30 days.
--   * Tables: RLS on, no grants. link_accounts is NOT audited by _trg_audit on
--     purpose (it would copy password hashes and CNICs into audit_logs);
--     every decision goes to link_access_log instead.

-- ── tables ────────────────────────────────────────────────────────────────
ALTER TABLE public.availability_links
  ADD COLUMN IF NOT EXISTS login_mode text NOT NULL DEFAULT 'off';
DO $$ BEGIN
  ALTER TABLE public.availability_links ADD CONSTRAINT availability_links_login_mode_chk
    CHECK (login_mode IN ('off', 'signup', 'required'));
EXCEPTION WHEN duplicate_object THEN NULL; END $$;

CREATE TABLE IF NOT EXISTS public.link_accounts (
  id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id      uuid NOT NULL REFERENCES public.companies(id),
  full_name       text NOT NULL,
  phone           text NOT NULL,                 -- 03XXXXXXXXX
  cnic            text,                          -- 12345-1234567-1
  password_hash   text,
  kind            text NOT NULL DEFAULT 'signup' CHECK (kind IN ('signup', 'crm')),
  sales_user_id   uuid REFERENCES public.sales_users(id),
  status          text NOT NULL DEFAULT 'pending'
                  CHECK (status IN ('pending', 'approved', 'rejected', 'blocked')),
  decided_by      uuid REFERENCES public.sales_users(id),
  decided_at      timestamptz,
  decision_note   text,
  failed_attempts int NOT NULL DEFAULT 0,
  locked_until    timestamptz,
  last_login_at   timestamptz,
  signup_link_id  uuid REFERENCES public.availability_links(id),
  created_at      timestamptz NOT NULL DEFAULT now(),
  updated_at      timestamptz NOT NULL DEFAULT now(),
  UNIQUE (company_id, phone)
);

CREATE TABLE IF NOT EXISTS public.link_sessions (
  id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  account_id    uuid NOT NULL REFERENCES public.link_accounts(id) ON DELETE CASCADE,
  link_id       uuid REFERENCES public.availability_links(id),
  token_hash    text NOT NULL UNIQUE,
  device        text,
  created_at    timestamptz NOT NULL DEFAULT now(),
  last_seen_at  timestamptz NOT NULL DEFAULT now(),
  expires_at    timestamptz NOT NULL DEFAULT now() + interval '30 days',
  revoked_at    timestamptz,
  revoked_why   text
);
CREATE INDEX IF NOT EXISTS link_sessions_account_idx ON public.link_sessions (account_id);

CREATE TABLE IF NOT EXISTS public.link_access_log (
  id          bigserial PRIMARY KEY,
  account_id  uuid REFERENCES public.link_accounts(id) ON DELETE SET NULL,
  link_id     uuid,
  action      text NOT NULL,     -- signup / login / login_failed / locked / crm_login / logout / approve / reject / block / unblock / reset
  by_sales_user uuid,
  note        text,
  at          timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS link_access_log_link_at_idx ON public.link_access_log (link_id, at);

ALTER TABLE public.link_accounts   ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.link_sessions   ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.link_access_log ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.link_accounts, public.link_sessions, public.link_access_log FROM PUBLIC, anon, authenticated;
REVOKE ALL ON SEQUENCE public.link_access_log_id_seq FROM PUBLIC, anon, authenticated;

-- ── helpers (not callable from outside) ─────────────────────────────────────
CREATE OR REPLACE FUNCTION public._link_header_session()
RETURNS text LANGUAGE plpgsql STABLE SET search_path = public AS $$
DECLARE v text;
BEGIN
  BEGIN
    v := NULLIF(btrim(current_setting('request.headers', true)::json ->> 'x-link-session'), '');
  EXCEPTION WHEN others THEN v := NULL;
  END;
  RETURN v;
END $$;

-- the approved account signed in on this request, for this company (NULL row if none)
CREATE OR REPLACE FUNCTION public._link_session_account(p_company uuid)
RETURNS public.link_accounts LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
DECLARE v_tok text := public._link_header_session(); v_a public.link_accounts;
BEGIN
  IF v_tok IS NULL OR p_company IS NULL THEN RETURN v_a; END IF;
  SELECT a.* INTO v_a
    FROM public.link_sessions s JOIN public.link_accounts a ON a.id = s.account_id
   WHERE s.token_hash = public._availability_token_hash(v_tok)
     AND s.revoked_at IS NULL AND s.expires_at > now()
     AND a.company_id = p_company AND a.status = 'approved'
   LIMIT 1;
  RETURN v_a;
END $$;

-- THE GATE. true when the link needs no sign-in, or this request carries an approved one.
CREATE OR REPLACE FUNCTION public._link_session_ok(l public.availability_links)
RETURNS boolean LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF COALESCE(l.login_mode, 'off') <> 'required' THEN RETURN true; END IF;
  RETURN (public._link_session_account(l.company_id)).id IS NOT NULL;
END $$;

-- only Rashid approves (ZZTEST so the test suite can run)
CREATE OR REPLACE FUNCTION public._link_is_approver(a public.link_accounts)
RETURNS boolean LANGUAGE sql STABLE SET search_path = public AS $$
  -- COALESCE: a NULL here would pass "IF NOT approver" in the callers
  SELECT COALESCE(a.id IS NOT NULL AND a.status = 'approved' AND (
         a.sales_user_id = '015effd0-7ac7-4939-a1b3-dd2826ab8fba'::uuid      -- Rashid Manzoor
      OR a.company_id   = 'a2915ce7-c01c-463b-ba50-b144b2240337'::uuid), false);  -- ZZTEST internal
$$;

CREATE OR REPLACE FUNCTION public._link_by_token(p_token text)
RETURNS public.availability_links LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT * FROM public.availability_links
   WHERE token_hash = public._availability_token_hash(COALESCE(p_token, ''))
     AND NOT revoked AND (expires_at IS NULL OR expires_at > now())
$$;

-- a new session: random token returned once, only its hash kept; at most 2 live per account
CREATE OR REPLACE FUNCTION public._link_new_session(p_account uuid, p_link uuid, p_device text)
RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_tok text := encode(extensions.gen_random_bytes(24), 'hex');
BEGIN
  -- clock_timestamp, not now(): two sign-ins in one transaction must still have an order
  INSERT INTO public.link_sessions (account_id, link_id, token_hash, device, created_at)
  VALUES (p_account, p_link, public._availability_token_hash(v_tok), left(NULLIF(btrim(p_device), ''), 200),
          clock_timestamp());
  UPDATE public.link_sessions SET revoked_at = now(), revoked_why = 'third device'
   WHERE id IN (SELECT id FROM public.link_sessions
                 WHERE account_id = p_account AND revoked_at IS NULL AND expires_at > now()
                 ORDER BY created_at DESC OFFSET 2);
  UPDATE public.link_accounts SET last_login_at = now(), failed_attempts = 0, locked_until = NULL,
         updated_at = now() WHERE id = p_account;
  RETURN v_tok;
END $$;

REVOKE ALL ON FUNCTION public._link_header_session(), public._link_session_account(uuid),
  public._link_session_ok(public.availability_links), public._link_is_approver(public.link_accounts),
  public._link_by_token(text), public._link_new_session(uuid, uuid, text) FROM PUBLIC, anon, authenticated;

-- ── what the page calls ──────────────────────────────────────────────────
-- where this phone stands on this link. Says nothing about a link that is not good.
CREATE OR REPLACE FUNCTION public.link_auth_state(p_token text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_l public.availability_links := public._link_by_token(p_token);
        v_a public.link_accounts; v_pend int := 0; v_co text; v_code text;
BEGIN
  IF v_l.id IS NULL THEN RETURN jsonb_build_object('success', false, 'error', 'not_available'); END IF;
  v_a := public._link_session_account(v_l.company_id);
  IF v_a.id IS NOT NULL THEN
    UPDATE public.link_sessions SET last_seen_at = now()
     WHERE token_hash = public._availability_token_hash(public._link_header_session());
  END IF;
  IF public._link_is_approver(v_a) THEN
    SELECT count(*) INTO v_pend FROM public.link_accounts WHERE company_id = v_l.company_id AND status = 'pending';
  END IF;
  -- the project's own name on the gate (Awami's company carries the group's name)
  SELECT p.project_name, c.company_code INTO v_co, v_code
    FROM public.projects p JOIN public.companies c ON c.id = v_l.company_id
   WHERE p.id = v_l.project_id;
  RETURN jsonb_build_object('success', true, 'mode', v_l.login_mode,
    'company', v_co, 'company_code', v_code,
    'signed_in', v_a.id IS NOT NULL,
    'name', v_a.full_name, 'phone', v_a.phone,
    'approver', public._link_is_approver(v_a), 'pending', v_pend);
END $$;

CREATE OR REPLACE FUNCTION public.link_signup(p_token text, p_name text, p_phone text, p_cnic text, p_password text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_l public.availability_links := public._link_by_token(p_token);
        v_name text := regexp_replace(btrim(COALESCE(p_name, '')), '\s+', ' ', 'g');
        v_ph text := public._normalize_pk_mobile(p_phone);
        v_cd text := regexp_replace(COALESCE(p_cnic, ''), '[^0-9]', '', 'g');
        v_a public.link_accounts; v_hour int;
BEGIN
  IF v_l.id IS NULL OR v_l.login_mode = 'off' THEN
    RETURN jsonb_build_object('success', false, 'error', 'not_available'); END IF;
  IF length(v_name) < 3 THEN
    RETURN jsonb_build_object('success', false, 'error', 'name', 'message', 'Enter your full name.'); END IF;
  IF v_ph IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'phone', 'message', 'Enter your 11-digit mobile, e.g. 03001234567.'); END IF;
  IF length(v_cd) <> 13 THEN
    RETURN jsonb_build_object('success', false, 'error', 'cnic', 'message', 'Enter your 13-digit CNIC.'); END IF;
  IF length(COALESCE(p_password, '')) < 8 THEN
    RETURN jsonb_build_object('success', false, 'error', 'password', 'message', 'Password must be at least 8 characters.'); END IF;

  SELECT count(*) INTO v_hour FROM public.link_access_log
   WHERE link_id = v_l.id AND action = 'signup' AND at > now() - interval '1 hour';
  IF v_hour >= 30 THEN
    RETURN jsonb_build_object('success', false, 'error', 'busy', 'message', 'Too many sign-ups right now. Try again in an hour.'); END IF;

  SELECT * INTO v_a FROM public.link_accounts WHERE company_id = v_l.company_id AND phone = v_ph FOR UPDATE;
  IF v_a.id IS NOT NULL AND v_a.password_hash IS NOT NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'taken',
      'message', 'This mobile is already registered. Sign in instead.'); END IF;
  IF v_a.status IN ('blocked', 'rejected') THEN
    RETURN jsonb_build_object('success', false, 'error', 'taken',
      'message', 'This mobile cannot sign up. Contact the office.'); END IF;

  IF v_a.id IS NULL THEN
    INSERT INTO public.link_accounts (company_id, full_name, phone, cnic, password_hash, signup_link_id)
    VALUES (v_l.company_id, v_name, v_ph,
            substr(v_cd, 1, 5) || '-' || substr(v_cd, 6, 7) || '-' || substr(v_cd, 13, 1),
            extensions.crypt(p_password, extensions.gen_salt('bf', 10)), v_l.id)
    RETURNING * INTO v_a;
  ELSE
    -- a password reset by Rashid: a new password, and his approval again
    UPDATE public.link_accounts SET full_name = v_name,
           cnic = substr(v_cd, 1, 5) || '-' || substr(v_cd, 6, 7) || '-' || substr(v_cd, 13, 1),
           password_hash = extensions.crypt(p_password, extensions.gen_salt('bf', 10)),
           status = 'pending', decided_by = NULL, decided_at = NULL, updated_at = now()
     WHERE id = v_a.id;
  END IF;
  INSERT INTO public.link_access_log (account_id, link_id, action) VALUES (v_a.id, v_l.id, 'signup');
  RETURN jsonb_build_object('success', true, 'status', 'pending');
END $$;

CREATE OR REPLACE FUNCTION public.link_login(p_token text, p_phone text, p_password text, p_device text DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_l public.availability_links := public._link_by_token(p_token);
        v_ph text := public._normalize_pk_mobile(p_phone);
        v_a public.link_accounts; v_bad int; v_tok text;
BEGIN
  IF v_l.id IS NULL OR v_l.login_mode = 'off' THEN
    RETURN jsonb_build_object('success', false, 'error', 'not_available'); END IF;
  -- a whole-link ceiling on wrong tries, whoever they are
  SELECT count(*) INTO v_bad FROM public.link_access_log
   WHERE link_id = v_l.id AND action = 'login_failed' AND at > now() - interval '10 minutes';
  IF v_bad >= 60 THEN
    RETURN jsonb_build_object('success', false, 'error', 'busy', 'message', 'Too many tries. Wait a few minutes.'); END IF;

  SELECT * INTO v_a FROM public.link_accounts WHERE company_id = v_l.company_id AND phone = v_ph FOR UPDATE;
  IF v_a.id IS NOT NULL AND v_a.locked_until > now() THEN
    RETURN jsonb_build_object('success', false, 'error', 'locked',
      'message', 'Too many wrong passwords. Try again after ' ||
                 to_char(v_a.locked_until AT TIME ZONE 'Asia/Karachi', 'HH12:MI AM') || '.'); END IF;
  IF v_a.id IS NULL OR v_a.password_hash IS NULL
     OR v_a.password_hash <> extensions.crypt(COALESCE(p_password, ''), v_a.password_hash) THEN
    INSERT INTO public.link_access_log (account_id, link_id, action) VALUES (v_a.id, v_l.id, 'login_failed');
    IF v_a.id IS NOT NULL AND v_a.password_hash IS NOT NULL THEN
      UPDATE public.link_accounts SET failed_attempts = failed_attempts + 1,
             locked_until = CASE WHEN failed_attempts + 1 >= 5 THEN now() + interval '15 minutes' END,
             updated_at = now()
       WHERE id = v_a.id;
    END IF;
    RETURN jsonb_build_object('success', false, 'error', 'wrong', 'message', 'Wrong mobile or password.');
  END IF;
  IF v_a.status = 'pending' THEN
    RETURN jsonb_build_object('success', false, 'error', 'pending',
      'message', 'Your sign-up is waiting for approval.'); END IF;
  IF v_a.status <> 'approved' THEN
    RETURN jsonb_build_object('success', false, 'error', 'blocked',
      'message', 'This account cannot sign in. Contact the office.'); END IF;

  v_tok := public._link_new_session(v_a.id, v_l.id, p_device);
  INSERT INTO public.link_access_log (account_id, link_id, action) VALUES (v_a.id, v_l.id, 'login');
  RETURN jsonb_build_object('success', true, 'session', v_tok, 'name', v_a.full_name);
END $$;

-- a CRM member: their CRM session (from sales_login on this page) opens the link, no approval
CREATE OR REPLACE FUNCTION public.link_login_crm(p_token text, p_sales_session text, p_device text DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_l public.availability_links := public._link_by_token(p_token);
        v_su public.sales_users; v_ph text; v_a public.link_accounts; v_tok text;
BEGIN
  IF v_l.id IS NULL OR v_l.login_mode = 'off' THEN
    RETURN jsonb_build_object('success', false, 'error', 'not_available'); END IF;
  SELECT u.* INTO v_su FROM public.sales_sessions ss JOIN public.sales_users u ON u.id = ss.sales_user_id
   WHERE ss.session_token = p_sales_session AND ss.expires_at > now()
     AND u.company_id = v_l.company_id
     AND u.is_active AND u.status = 'active';
  IF v_su.id IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'crm', 'message',
      'This CRM sign-in is not a member of this company.'); END IF;
  v_ph := COALESCE(public._normalize_pk_mobile(v_su.phone), v_su.phone);

  SELECT * INTO v_a FROM public.link_accounts
   WHERE company_id = v_l.company_id AND (sales_user_id = v_su.id OR phone = v_ph)
   ORDER BY (sales_user_id = v_su.id) DESC LIMIT 1 FOR UPDATE;
  IF v_a.status IN ('blocked', 'rejected') THEN
    RETURN jsonb_build_object('success', false, 'error', 'blocked',
      'message', 'This account cannot sign in. Contact the office.'); END IF;
  IF v_a.id IS NULL THEN
    INSERT INTO public.link_accounts (company_id, full_name, phone, cnic, kind, sales_user_id, status, decided_at, decision_note)
    VALUES (v_l.company_id, v_su.full_name, v_ph, v_su.cnic, 'crm', v_su.id, 'approved', now(), 'CRM member')
    RETURNING * INTO v_a;
  ELSE
    UPDATE public.link_accounts SET sales_user_id = v_su.id, status = 'approved',
           decided_at = COALESCE(decided_at, now()), decision_note = COALESCE(decision_note, 'CRM member'),
           updated_at = now()
     WHERE id = v_a.id RETURNING * INTO v_a;
  END IF;
  v_tok := public._link_new_session(v_a.id, v_l.id, p_device);
  INSERT INTO public.link_access_log (account_id, link_id, action) VALUES (v_a.id, v_l.id, 'crm_login');
  RETURN jsonb_build_object('success', true, 'session', v_tok, 'name', v_a.full_name);
END $$;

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

-- Rashid's list: everyone who signed up or signed in on this company's link
CREATE OR REPLACE FUNCTION public.link_access_list(p_token text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_l public.availability_links := public._link_by_token(p_token); v_me public.link_accounts;
BEGIN
  IF v_l.id IS NULL THEN RETURN jsonb_build_object('success', false, 'error', 'not_available'); END IF;
  v_me := public._link_session_account(v_l.company_id);
  IF NOT public._link_is_approver(v_me) THEN RETURN jsonb_build_object('success', false, 'error', 'forbidden'); END IF;
  RETURN jsonb_build_object('success', true, 'rows', COALESCE((
    SELECT jsonb_agg(jsonb_build_object(
             'id', a.id, 'name', a.full_name, 'phone', a.phone, 'cnic', a.cnic, 'kind', a.kind,
             'status', a.status, 'created_at', a.created_at, 'decided_at', a.decided_at,
             'decided_by', (SELECT full_name FROM public.sales_users WHERE id = a.decided_by),
             'note', a.decision_note, 'last_login_at', a.last_login_at,
             'devices', (SELECT count(*) FROM public.link_sessions s
                          WHERE s.account_id = a.id AND s.revoked_at IS NULL AND s.expires_at > now()),
             'has_password', a.password_hash IS NOT NULL)
           ORDER BY (a.status = 'pending') DESC, a.created_at DESC)
      FROM public.link_accounts a WHERE a.company_id = v_l.company_id), '[]'::jsonb));
END $$;

-- approve / reject / block / unblock / reset (forgotten password: signs up again, approval again)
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
    RETURN jsonb_build_object('success', false, 'error', 'self', 'message', 'You cannot do this to your own sign-in.'); END IF;

  v_new := CASE p_action
             WHEN 'approve' THEN CASE WHEN v_a.status = 'pending' AND v_a.password_hash IS NOT NULL THEN 'approved' END
             WHEN 'reject'  THEN CASE WHEN v_a.status = 'pending' THEN 'rejected' END
             WHEN 'block'   THEN CASE WHEN v_a.status IN ('approved', 'pending') THEN 'blocked' END
             WHEN 'unblock' THEN CASE WHEN v_a.status IN ('blocked', 'rejected') THEN 'approved' END
             WHEN 'reset'   THEN CASE WHEN v_a.kind = 'signup' AND v_a.status = 'approved' THEN 'pending' END
           END;
  IF v_new IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'not_allowed', 'message', 'That cannot be done to this account now.'); END IF;
  IF v_new = 'approved' AND v_a.kind = 'signup' AND v_a.password_hash IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'not_allowed', 'message', 'This account has no password yet.'); END IF;

  UPDATE public.link_accounts SET status = v_new,
         password_hash = CASE WHEN p_action = 'reset' THEN NULL ELSE password_hash END,
         failed_attempts = 0, locked_until = NULL,
         decided_by = v_me.sales_user_id, decided_at = now(),
         decision_note = COALESCE(v_note, decision_note), updated_at = now()
   WHERE id = v_a.id;
  IF v_new <> 'approved' THEN
    UPDATE public.link_sessions SET revoked_at = now(), revoked_why = p_action
     WHERE account_id = v_a.id AND revoked_at IS NULL;
  END IF;
  INSERT INTO public.link_access_log (account_id, link_id, action, by_sales_user, note)
  VALUES (v_a.id, v_l.id, p_action, v_me.sales_user_id, v_note);
  RETURN jsonb_build_object('success', true, 'status', v_new);
END $$;

REVOKE ALL ON FUNCTION public.link_auth_state(text), public.link_signup(text, text, text, text, text),
  public.link_login(text, text, text, text), public.link_login_crm(text, text, text), public.link_logout(),
  public.link_access_list(text), public.link_access_decide(text, uuid, text, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.link_auth_state(text), public.link_signup(text, text, text, text, text),
  public.link_login(text, text, text, text), public.link_login_crm(text, text, text), public.link_logout(),
  public.link_access_list(text), public.link_access_decide(text, uuid, text, text) TO anon, authenticated;

-- ── the gate on every function that opens a link by its token ──────────────
-- Patched from the LIVE body at one anchor each; refuses to run if the anchor
-- is not there exactly once. Grants are kept by CREATE OR REPLACE.
DO $$
DECLARE
  v_anchor constant text := 'AND NOT revoked AND (expires_at IS NULL OR expires_at > now())';
  v_gate   constant text := 'AND NOT revoked AND (expires_at IS NULL OR expires_at > now()) AND public._link_session_ok(availability_links)';
  v_fn text; v_oid oid; v_def text; v_n int; v_done int := 0;
BEGIN
  FOREACH v_fn IN ARRAY ARRAY[
    'get_public_availability', 'get_request_status', 'submit_change_request',
    'get_availability_report', 'update_availability_prices', 'get_availability_price_log',
    'release_availability_unit', 'get_availability_releases', 'remember_availability_room',
    'forget_availability_room', 'get_hold_decisions', 'decide_holds', 'set_hold_contact',
    'submit_availability_request', 'submit_availability_requests', 'get_token_report_room',
    'get_unit_trail', 'get_link_unit_receipts', 'submit_link_payment', 'get_link_payment_status',
    'get_recovery_list', '_saf_room']
  LOOP
    SELECT p.oid INTO STRICT v_oid FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
     WHERE n.nspname = 'public' AND p.proname = v_fn;
    v_def := pg_get_functiondef(v_oid);
    IF position('_link_session_ok' IN v_def) > 0 THEN CONTINUE; END IF;   -- already gated
    v_n := (length(v_def) - length(replace(v_def, v_anchor, ''))) / length(v_anchor);
    IF v_n <> 1 THEN RAISE EXCEPTION 'link gate: % has the anchor % times', v_fn, v_n; END IF;
    EXECUTE replace(v_def, v_anchor, v_gate);
    v_done := v_done + 1;
  END LOOP;
  RAISE NOTICE 'link gate added to % functions', v_done;
END $$;

-- a signed-in request is in the account's name and mobile, not what was typed
DO $$
DECLARE
  v_anchor constant text := 'IF NOT FOUND THEN RETURN jsonb_build_object(''success'', false, ''error'', ''not_available''); END IF;';
  v_add    constant text := 'IF NOT FOUND THEN RETURN jsonb_build_object(''success'', false, ''error'', ''not_available''); END IF;
  DECLARE v_la public.link_accounts := public._link_session_account(v_link.company_id);   -- 20261224a
  BEGIN
    IF v_la.id IS NOT NULL THEN
      p_name := v_la.full_name; p_phone := v_la.phone;
      PERFORM public._rms_actor(v_la.full_name, ''link'');
    END IF;
  END;';
  v_def text; v_n int;
BEGIN
  v_def := pg_get_functiondef('public.submit_availability_request(text,text,integer,text,uuid,text)'::regprocedure);
  IF position('v_la public.link_accounts' IN v_def) > 0 THEN RETURN; END IF;
  v_n := (length(v_def) - length(replace(v_def, v_anchor, ''))) / length(v_anchor);
  IF v_n <> 1 THEN RAISE EXCEPTION 'link name: anchor found % times', v_n; END IF;
  EXECUTE replace(v_def, v_anchor, v_add);
END $$;
