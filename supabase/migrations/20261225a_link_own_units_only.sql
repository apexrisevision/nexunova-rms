-- APPLIED 2026-12-25 as version 20261225065833 (Rashid: "yes")
-- 20261225a: on a link with a login, each agent sees only their own (Rashid, 25-Dec-2026:
--   "units se ye hide kar do k unit kis ne sold, hold, reserve, v.hold ya sold p kiya aur sold
--    prices ... har aik agent ko apna data show kare ... sold by aur jis rate pe sale kiya ...
--    kisi b dosray agent ko show na kare"; plan agreed with "haan").
--
-- Only links whose login_mode is not 'off' (today: Awami). KBH, FMH and every 'off' link
-- answer exactly as before.
--   * A taken unit shows its status (Sold, Sold (P), V.Hold, Reserve...) to everyone, with no
--     name and no price.
--   * The logged-in agent's OWN units also carry the name (w), and where a sale is booked the
--     sale's total (v) and rate per sq.ft (sr).
--   * An available unit keeps its basic price, as before.
--   * The "lapsing in two days" list carries only the agent's own holds.
--   * Own = the hold's requested_by_agent_id, or the booked sale's agent_id, is the agent
--     this link account belongs to.
-- Which agent a link account is: link_accounts.agent_id when Rashid has set it in the
-- Access list; otherwise the one agent of that company whose mobile is the account's
-- mobile (none, or more than one, = no agent, so only status shows).
-- The Directors' Room, reports and the unit trail are untouched (password, everything).

ALTER TABLE public.link_accounts ADD COLUMN IF NOT EXISTS agent_id uuid REFERENCES public.agents(id);

CREATE OR REPLACE FUNCTION public._link_account_agent(a public.link_accounts)
RETURNS uuid LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT CASE WHEN a.id IS NULL THEN NULL
              WHEN a.agent_id IS NOT NULL THEN a.agent_id
              ELSE (SELECT CASE WHEN count(*) = 1 THEN (array_agg(g.id))[1] END
                      FROM public.agents g
                     WHERE g.company_id = a.company_id
                       AND public._normalize_pk_mobile(g.phone) = a.phone) END
$$;
REVOKE ALL ON FUNCTION public._link_account_agent(public.link_accounts) FROM PUBLIC, anon, authenticated;

-- the payload: patched from the LIVE body at seven anchors, each required exactly once
DO $$
DECLARE v_def text; v_new text;
  PROCEDURE_NAME constant text := 'public.get_public_availability(text)';
  a text[][] := ARRAY[
    -- 1. two new variables
    ARRAY['        v_units text[]; v_unit text; v_lapsing jsonb;
BEGIN',
          '        v_units text[]; v_unit text; v_lapsing jsonb;
        v_hide boolean; v_ag uuid;   -- 20261225a: own units only, behind a login
BEGIN'],
    -- 2. who is looking
    ARRAY['  UPDATE public.availability_links
     SET views = views + 1, last_viewed_at = now()
   WHERE id = v_link.id;',
          '  UPDATE public.availability_links
     SET views = views + 1, last_viewed_at = now()
   WHERE id = v_link.id;

  /* 20261225a: behind a login, names and taken prices go only to their own agent */
  v_hide := COALESCE(v_link.login_mode, ''off'') <> ''off'';
  IF v_hide THEN
    v_ag := public._link_account_agent(public._link_session_account(v_link.company_id));
  END IF;'],
    -- 3. the name: everyone as before on an open link; behind a login, only the owner
    ARRAY['''w'', NULLIF(TRIM(rq.requested_by_name), ''''),',
          '''w'', CASE WHEN NOT v_hide THEN NULLIF(TRIM(rq.requested_by_name), '''')
                                                 WHEN v_ag IS NOT NULL AND (rq.requested_by_agent_id = v_ag OR sl.agent_id = v_ag)
                                                 THEN COALESCE(NULLIF(TRIM(rq.requested_by_name), ''''), sl.agent_name) END,'],
    -- 4. the price: basic price on a free unit; on a taken one, only the owner's own sale
    ARRAY['THEN jsonb_build_object(''v'', u.base_price)',
          'THEN CASE WHEN NOT v_hide OR (st.state = ''available'' AND COALESCE(cs.is_available,false))
                                          THEN jsonb_build_object(''v'', u.base_price)
                                     WHEN v_ag IS NOT NULL AND sl.agent_id = v_ag AND sl.total_amount > 0
                                          THEN jsonb_build_object(''v'', sl.total_amount, ''sr'', sl.price_per_sqft)
                                     ELSE ''{}''::jsonb END'],
    -- 5. the hold's agent
    ARRAY['        SELECT r.requested_by_name, r.token_received, r.token_amount
',
          '        SELECT r.requested_by_name, r.token_received, r.token_amount, r.requested_by_agent_id
'],
    -- 6. the booked sale, only looked up behind a login
    ARRAY['      ) rq ON true
',
          '      ) rq ON true
      LEFT JOIN LATERAL (
        SELECT s.agent_id, s.total_amount, s.price_per_sqft, g.full_name AS agent_name
          FROM public.sales s
          LEFT JOIN public.agents g ON g.id = s.agent_id
         WHERE v_hide AND s.unit_id = u.id AND s.status IN (''active'', ''completed'')
         ORDER BY s.created_at DESC
         LIMIT 1
      ) sl ON true
'],
    -- 7. lapsing: only the owner's own holds behind a login
    ARRAY['         AND r.expiry_date <= now() + interval ''2 days''
',
          '         AND r.expiry_date <= now() + interval ''2 days''
         AND (NOT v_hide OR (v_ag IS NOT NULL AND r.requested_by_agent_id = v_ag))
']
  ];
  i int; n int;
BEGIN
  v_def := pg_get_functiondef(PROCEDURE_NAME::regprocedure);
  IF position('20261225a' IN v_def) > 0 THEN RETURN; END IF;
  v_new := v_def;
  FOR i IN 1 .. array_length(a, 1) LOOP
    n := (length(v_new) - length(replace(v_new, a[i][1], ''))) / length(a[i][1]);
    IF n <> 1 THEN RAISE EXCEPTION 'get_public_availability anchor % found % times', i, n; END IF;
    v_new := replace(v_new, a[i][1], a[i][2]);
  END LOOP;
  EXECUTE v_new;
END $$;

-- Rashid's list also says which agent each account is, and offers the agents to pick from
CREATE OR REPLACE FUNCTION public.link_access_list(p_token text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_l public.availability_links := public._link_by_token(p_token); v_me public.link_accounts;
BEGIN
  IF v_l.id IS NULL THEN RETURN jsonb_build_object('success', false, 'error', 'not_available'); END IF;
  v_me := public._link_session_account(v_l.company_id);
  IF NOT public._link_is_approver(v_me) THEN RETURN jsonb_build_object('success', false, 'error', 'forbidden'); END IF;
  RETURN jsonb_build_object('success', true,
    'rows', COALESCE((
      SELECT jsonb_agg(jsonb_build_object(
               'id', a.id, 'name', a.full_name, 'phone', a.phone, 'cnic', a.cnic,
               'status', a.status, 'approver', a.is_approver, 'me', a.id = v_me.id,
               'created_at', a.created_at, 'decided_at', a.decided_at,
               'decided_by', (SELECT full_name FROM public.link_accounts d WHERE d.id = a.decided_by),
               'note', a.decision_note, 'last_login_at', a.last_login_at,
               'devices', (SELECT count(*) FROM public.link_sessions s
                            WHERE s.account_id = a.id AND s.revoked_at IS NULL AND s.expires_at > now()),
               'has_pin', a.password_hash IS NOT NULL,
               'agent_id', public._link_account_agent(a),
               'agent_name', (SELECT g.full_name FROM public.agents g WHERE g.id = public._link_account_agent(a)),
               'agent_set', a.agent_id IS NOT NULL)
             ORDER BY (a.status = 'pending') DESC, a.created_at DESC)
        FROM public.link_accounts a WHERE a.company_id = v_l.company_id), '[]'::jsonb),
    'agents', COALESCE((
      SELECT jsonb_agg(jsonb_build_object('id', g.id, 'name', g.full_name, 'code', g.agent_code)
                       ORDER BY lower(g.full_name))
        FROM public.agents g
       WHERE g.company_id = v_l.company_id AND COALESCE(g.status, 'active') <> 'terminated'), '[]'::jsonb));
END $$;

-- set which agent an account is (NULL = back to matching by mobile)
CREATE OR REPLACE FUNCTION public.link_access_set_agent(p_token text, p_account uuid, p_agent uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_l public.availability_links := public._link_by_token(p_token);
        v_me public.link_accounts; v_a public.link_accounts;
BEGIN
  IF v_l.id IS NULL THEN RETURN jsonb_build_object('success', false, 'error', 'not_available'); END IF;
  v_me := public._link_session_account(v_l.company_id);
  IF NOT public._link_is_approver(v_me) THEN RETURN jsonb_build_object('success', false, 'error', 'forbidden'); END IF;
  SELECT * INTO v_a FROM public.link_accounts WHERE id = p_account AND company_id = v_l.company_id FOR UPDATE;
  IF v_a.id IS NULL THEN RETURN jsonb_build_object('success', false, 'error', 'not_found'); END IF;
  IF p_agent IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.agents WHERE id = p_agent AND company_id = v_l.company_id) THEN
    RETURN jsonb_build_object('success', false, 'error', 'agent', 'message', 'That agent is not in this company.'); END IF;
  UPDATE public.link_accounts SET agent_id = p_agent, updated_at = now() WHERE id = v_a.id RETURNING * INTO v_a;
  INSERT INTO public.link_access_log (account_id, link_id, action, by_account, note)
  VALUES (v_a.id, v_l.id, 'set_agent', v_me.id, COALESCE(p_agent::text, 'by mobile'));
  RETURN jsonb_build_object('success', true, 'agent_id', public._link_account_agent(v_a),
    'agent_name', (SELECT full_name FROM public.agents WHERE id = public._link_account_agent(v_a)),
    'agent_set', v_a.agent_id IS NOT NULL);
END $$;
REVOKE ALL ON FUNCTION public.link_access_set_agent(text, uuid, uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.link_access_set_agent(text, uuid, uuid) TO anon, authenticated;
