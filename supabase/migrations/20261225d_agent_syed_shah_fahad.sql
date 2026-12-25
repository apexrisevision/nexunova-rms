-- APPLIED 2026-12-25 as version 20261225094053 (Rashid: "yes")
-- 20261225d: Syed Shah Fahad Agha made an Awami agent and his holds filed under him (Rashid,
-- 25-Dec-2026: "Syed Shah fahad also joined, connect it also with Syed Shah Fahad / Shah Fahad /
-- Syed Shah Fahad Agha").
-- * New agent "Syed Shah Fahad Agha" (Awami Market, the name he signed up with), next code from
--   generate_agent_code; his mobile copied from his link sign-up (not written here: public repo).
-- * Aliases "Syed Shah Fahad", "Shah Fahad", "Syed Shah Fahad Agha": a hold typed with any of
--   them files under him from now on (agent_name_aliases, as for Waqar and Syed Abdurehman).
-- * His active holds typed with those names and no agent (2 today: GF-121, GF-187) get
--   requested_by_agent_id; typed name, status, expiry and token untouched.
-- * His link account is tied to the agent.
DO $$
DECLARE
  v_co constant uuid := '96d210e7-e63b-4ef0-b1d0-74e622eac7ce';
  v_pr constant uuid := '59ded55b-9bc2-45b2-a372-49fc31807fa9';
  v_acc constant uuid := 'da1941bb-bca2-49d3-af42-6dc79820b485';
  v_names constant text[] := ARRAY['Syed Shah Fahad Agha', 'Syed Shah Fahad', 'Shah Fahad'];
  v_ag uuid; v_n int; v_nm text;
BEGIN
  PERFORM public._rms_actor('Rashid', 'owner');
  PERFORM set_config('rms.audit_reason', 'Syed Shah Fahad Agha added as agent, his holds filed under him (Rashid, 25-Dec-2026)', true);
  SELECT id INTO v_ag FROM public.agents
   WHERE company_id = v_co AND public._hold_name_key(full_name) = public._hold_name_key('Syed Shah Fahad Agha');
  IF v_ag IS NULL THEN
    INSERT INTO public.agents (company_id, project_id, agent_code, full_name, phone, status, notes, created_by)
    SELECT v_co, v_pr, public.generate_agent_code(v_co, v_pr), 'Syed Shah Fahad Agha', a.phone, 'active',
           'Added 25-Dec-2026 on Rashid''s word: same person as the link account and the holds typed Syed Shah Fahad / Shah Fahad',
           '03b790d0-199b-4f5c-9010-a60a4129dc66'
      FROM public.link_accounts a WHERE a.id = v_acc
    RETURNING id INTO v_ag;
  END IF;
  IF v_ag IS NULL THEN RAISE EXCEPTION 'agent not created'; END IF;

  FOREACH v_nm IN ARRAY v_names LOOP
    IF EXISTS (SELECT 1 FROM public.agent_name_aliases WHERE company_id = v_co
                AND alias_key = public._hold_name_key(v_nm) AND agent_id <> v_ag) THEN
      RAISE EXCEPTION 'alias % already belongs to another agent', v_nm; END IF;
    INSERT INTO public.agent_name_aliases (company_id, agent_id, alias_key)
    SELECT v_co, v_ag, public._hold_name_key(v_nm)
     WHERE NOT EXISTS (SELECT 1 FROM public.agent_name_aliases WHERE company_id = v_co AND alias_key = public._hold_name_key(v_nm));
  END LOOP;

  UPDATE public.reservations r SET requested_by_agent_id = v_ag
    FROM public.units u
   WHERE u.id = r.unit_id AND u.project_id = v_pr AND r.status = 'active'
     AND r.requested_by_agent_id IS NULL
     AND public._hold_name_key(r.requested_by_name) IN
         (SELECT public._hold_name_key(x) FROM unnest(v_names) x);
  GET DIAGNOSTICS v_n = ROW_COUNT;
  IF v_n <> 2 THEN RAISE EXCEPTION 'expected 2 holds, found %', v_n; END IF;

  UPDATE public.link_accounts SET agent_id = v_ag, updated_at = now() WHERE id = v_acc;
  INSERT INTO public.link_access_log (account_id, link_id, action, by_account, note)
  VALUES (v_acc, 'd8dc6234-8bff-45aa-a242-841d3bb983b9', 'set_agent', '4fc63346-a308-4bb7-a3a5-8ce8b67266fa',
          v_ag::text || ' (new agent, on Rashid''s word)');
END $$;
