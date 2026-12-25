-- APPLIED 2026-12-25 as version 20261225073201 (Rashid: "yes")
-- 20261225c: Syed Abdurehman made an Awami agent and his holds filed under him (Rashid,
-- 25-Dec-2026: "syed abdurehman hai na, link it ... ye same hain").
-- * New agent "Syed Abdurehman" (Awami Market), next code from generate_agent_code; his mobile
--   is copied from his own link sign-up (not written in this file: the repo is public).
-- * Alias: a hold typed "Syed abdurehman" from now on files under him (agent_name_aliases,
--   the same path reserve_unit_desk uses for "Waqar").
-- * His 12 active holds typed "Syed abdurehman" (no agent) get requested_by_agent_id; the
--   typed name, status, expiry and token are untouched.
-- * His link account is tied to the agent, so on the link he sees those 12 as his own.
DO $$
DECLARE
  v_co constant uuid := '96d210e7-e63b-4ef0-b1d0-74e622eac7ce';
  v_pr constant uuid := '59ded55b-9bc2-45b2-a372-49fc31807fa9';
  v_acc constant uuid := '540e2a0b-6e26-4738-ad07-9807c638f290';
  v_ag uuid; v_n int;
BEGIN
  PERFORM public._rms_actor('Rashid', 'owner');
  PERFORM set_config('rms.audit_reason', 'Syed Abdurehman added as agent, his 12 holds filed under him (Rashid, 25-Dec-2026)', true);
  SELECT id INTO v_ag FROM public.agents
   WHERE company_id = v_co AND public._hold_name_key(full_name) = public._hold_name_key('Syed Abdurehman');
  IF v_ag IS NULL THEN
    INSERT INTO public.agents (company_id, project_id, agent_code, full_name, phone, status, notes, created_by)
    SELECT v_co, v_pr, public.generate_agent_code(v_co, v_pr), 'Syed Abdurehman', a.phone, 'active',
           'Added 25-Dec-2026 on Rashid''s word: same person as the link account and the holds typed "Syed abdurehman"',
           '03b790d0-199b-4f5c-9010-a60a4129dc66'
      FROM public.link_accounts a WHERE a.id = v_acc
    RETURNING id INTO v_ag;
  END IF;
  IF v_ag IS NULL THEN RAISE EXCEPTION 'agent not created'; END IF;

  INSERT INTO public.agent_name_aliases (company_id, agent_id, alias_key)
  SELECT v_co, v_ag, public._hold_name_key('Syed abdurehman')
   WHERE NOT EXISTS (SELECT 1 FROM public.agent_name_aliases
                      WHERE company_id = v_co AND alias_key = public._hold_name_key('Syed abdurehman'));

  UPDATE public.reservations r SET requested_by_agent_id = v_ag
    FROM public.units u
   WHERE u.id = r.unit_id AND u.project_id = v_pr AND r.status = 'active'
     AND r.requested_by_agent_id IS NULL
     AND public._hold_name_key(r.requested_by_name) = public._hold_name_key('Syed abdurehman');
  GET DIAGNOSTICS v_n = ROW_COUNT;
  IF v_n <> 12 THEN RAISE EXCEPTION 'expected 12 holds, found %', v_n; END IF;

  UPDATE public.link_accounts SET agent_id = v_ag, updated_at = now() WHERE id = v_acc;
  INSERT INTO public.link_access_log (account_id, link_id, action, by_account, note)
  VALUES (v_acc, 'd8dc6234-8bff-45aa-a242-841d3bb983b9', 'set_agent', '4fc63346-a308-4bb7-a3a5-8ce8b67266fa',
          v_ag::text || ' (new agent, on Rashid''s word)');
END $$;
