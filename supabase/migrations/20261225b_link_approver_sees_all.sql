-- APPLIED 2026-12-25 as version 20261225070510 (Rashid: "yes")
-- 20261225b: Rashid's own login on the link sees everything (Rashid, 25-Dec-2026: "kis kis ne sale
-- kiya kis kis rate pe sale kiya ... Rashid k login pe jaisay tha waisa hee show kare ... mere
-- ilawa sab pe implement ho").
-- The approver's login (link_accounts.is_approver = Rashid) gets every name and every lapsing
-- hold as before 20261225a, the basic price on every unit as before, and on a unit with a
-- booked sale the sale's own total and rate per sq.ft (who sold it: the hold's name, or the
-- sale's agent). Everyone else stays on 20261225a: own units only.
-- Patched from the LIVE body at four of 20261225a's own fragments, each required once.
DO $$
DECLARE v_def text; v_new text; i int; n int;
  a text[][] := ARRAY[
    ARRAY['        v_hide boolean; v_ag uuid;   -- 20261225a: own units only, behind a login',
          '        v_hide boolean; v_ag uuid;   -- 20261225a: own units only, behind a login
        v_boss boolean := false; v_me public.link_accounts;   -- 20261225b: the approver sees all'],
    ARRAY['  IF v_hide THEN
    v_ag := public._link_account_agent(public._link_session_account(v_link.company_id));
  END IF;',
          '  IF v_hide THEN
    v_me := public._link_session_account(v_link.company_id);
    v_ag := public._link_account_agent(v_me);
    v_boss := public._link_is_approver(v_me);          -- 20261225b
    IF v_boss THEN v_hide := false; END IF;
  END IF;'],
    ARRAY['''w'', CASE WHEN NOT v_hide THEN NULLIF(TRIM(rq.requested_by_name), '''')',
          '''w'', CASE WHEN v_boss THEN COALESCE(NULLIF(TRIM(rq.requested_by_name), ''''), sl.agent_name)
                                                 WHEN NOT v_hide THEN NULLIF(TRIM(rq.requested_by_name), '''')'],
    ARRAY['THEN CASE WHEN NOT v_hide OR (st.state = ''available'' AND COALESCE(cs.is_available,false))',
          'THEN CASE WHEN v_boss AND sl.total_amount > 0
                                          AND NOT (st.state = ''available'' AND COALESCE(cs.is_available,false))
                                          THEN jsonb_build_object(''v'', sl.total_amount, ''sr'', sl.price_per_sqft)
                                     WHEN NOT v_hide OR (st.state = ''available'' AND COALESCE(cs.is_available,false))'],
    ARRAY['         WHERE v_hide AND s.unit_id = u.id AND s.status IN (''active'', ''completed'')',
          '         WHERE (v_hide OR v_boss) AND s.unit_id = u.id AND s.status IN (''active'', ''completed'')']
  ];
BEGIN
  v_def := pg_get_functiondef('public.get_public_availability(text)'::regprocedure);
  IF position('20261225b' IN v_def) > 0 THEN RETURN; END IF;
  IF position('20261225a' IN v_def) = 0 THEN RAISE EXCEPTION '20261225a is not on get_public_availability'; END IF;
  v_new := v_def;
  FOR i IN 1 .. array_length(a, 1) LOOP
    n := (length(v_new) - length(replace(v_new, a[i][1], ''))) / length(a[i][1]);
    IF n <> 1 THEN RAISE EXCEPTION 'anchor % found % times', i, n; END IF;
    v_new := replace(v_new, a[i][1], a[i][2]);
  END LOOP;
  EXECUTE v_new;
END $$;
