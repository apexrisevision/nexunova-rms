-- ══ NexuFinance: JV-000034's two GF-176 lines put on Subhan Ullah (20261203g) ══
-- APPLIED 03-Dec-2026 as 20261203114040, on Rashid's yes.
-- Requested by Rashid Manzoor (CFO), 03-Dec-2026: "haan JV-000034 theek karo".
-- JV-000034 (02-Dec-2026, income recognition: received-to-date of 23 sold units moved 21100 → 40100) booked GF-176
-- (SAL-2026-0018) under Muhammad Ishfaq, because on 02-Dec the RMS client record of GF-176 wrongly carried his name (SAF-0036
-- had overwritten it; put right by 20261203b — GF-176 is Subhan Ullah's, CLT-2026-0012). Muhammad Ishfaq owns GF-112 only.
--   line 19  Dr 21100 32,10,000  GF-176 SAL-2026-0018 …   party Muhammad Ishfaq → Subhan Ullah
--   line 42  Cr 40100 32,10,000  Sale SAL-2026-0018 — GF-176 (Muhammad Ishfaq) …  party and the name in the memo → Subhan Ullah
-- Subhan Ullah is not yet an NF party: made through nf_create_party (customer). Amounts, heads, date and every other line
-- are not touched; both lines net to zero, so no balance moves. JV-000034 has no daily closing and was never exported.
-- As Rashid's own login for this transaction only (nf_voucher_legs_guard and nf_audit_row run as usual), with the reason
-- also written to nf_audit.

DO $m$
DECLARE
  v_co     constant uuid := '96d210e7-e63b-4ef0-b1d0-74e622eac7ce';
  v_rashid constant uuid := '315f2852-852f-4653-9253-a5a27a7828c8';
  v_jv     constant uuid := '8a65a209-bede-422f-8118-de66d84d424e';
  v_l19    constant uuid := 'a4b716c0-8012-4819-8667-1a0a2a982612';
  v_l42    constant uuid := '116d3197-bb1f-46de-9d43-d94eccb7026f';
  v_ishfaq constant uuid := '5a638a63-5b66-4643-88d2-c8aaeeeab7d3';
  v_party uuid; v_before jsonb; v_after jsonb; v_tb_before text; v_tb_after text; n int;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_rashid, 'role', 'authenticated')::text, true);
  IF public.nf_role(v_co) IS DISTINCT FROM 'director' THEN RAISE EXCEPTION 'Rashid is not an active NF director'; END IF;

  -- the state this was written against
  IF NOT EXISTS (SELECT 1 FROM public.nf_vouchers WHERE id = v_jv AND company_id = v_co AND voucher_no = 'JV-000034'
                    AND source = 'JV' AND status = 'POSTED' AND day_id IS NULL)
     OR EXISTS (SELECT 1 FROM public.nf_iif_batch_vouchers WHERE voucher_id = v_jv) THEN
    RAISE EXCEPTION 'JV-000034 is not the unexported journal voucher expected'; END IF;
  SELECT jsonb_agg(to_jsonb(l) ORDER BY l.line_no) INTO v_before FROM public.nf_voucher_legs l
   WHERE l.voucher_id = v_jv AND l.party_id = v_ishfaq
     AND ((l.id = v_l19 AND l.line_no = 19 AND l.account_code = '21100' AND l.debit = 3210000 AND l.credit = 0
           AND l.memo = 'GF-176 SAL-2026-0018 — received to date moved to sales')
       OR (l.id = v_l42 AND l.line_no = 42 AND l.account_code = '40100' AND l.credit = 3210000 AND l.debit = 0
           AND l.memo = 'Sale SAL-2026-0018 — GF-176 (Muhammad Ishfaq), received to date'));
  IF jsonb_array_length(COALESCE(v_before, '[]')) <> 2 THEN RAISE EXCEPTION 'the two GF-176 lines are not as expected'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.sales s JOIN public.clients c ON c.id = s.client_id
                  WHERE s.sale_number = 'SAL-2026-0018' AND s.company_id = v_co AND s.status = 'active'
                    AND c.client_code = 'CLT-2026-0012' AND c.full_name = 'Subhan Ullah') THEN
    RAISE EXCEPTION 'SAL-2026-0018 is not with Subhan Ullah in RMS'; END IF;
  SELECT md5(string_agg(account_code || ':' || s, ',' ORDER BY account_code)) INTO v_tb_before FROM (
    SELECT l.account_code, sum(l.debit - l.credit) s FROM public.nf_voucher_legs l JOIN public.nf_vouchers v ON v.id = l.voucher_id
     WHERE v.company_id = v_co AND v.status = 'POSTED' GROUP BY 1) x;

  -- the party
  SELECT id INTO v_party FROM public.nf_parties WHERE company_id = v_co AND normalized_name = 'subhan ullah';
  IF v_party IS NULL THEN v_party := (public.nf_create_party(v_co, 'Subhan Ullah', 'customer')->>'id')::uuid; END IF;

  -- the two lines
  UPDATE public.nf_voucher_legs SET party_id = v_party WHERE id = v_l19 AND party_id = v_ishfaq;
  GET DIAGNOSTICS n = ROW_COUNT; IF n <> 1 THEN RAISE EXCEPTION 'line 19: % rows', n; END IF;
  UPDATE public.nf_voucher_legs SET party_id = v_party, memo = 'Sale SAL-2026-0018 — GF-176 (Subhan Ullah), received to date'
   WHERE id = v_l42 AND party_id = v_ishfaq;
  GET DIAGNOSTICS n = ROW_COUNT; IF n <> 1 THEN RAISE EXCEPTION 'line 42: % rows', n; END IF;
  SELECT jsonb_agg(to_jsonb(l) ORDER BY l.line_no) INTO v_after FROM public.nf_voucher_legs l WHERE l.id IN (v_l19, v_l42);
  INSERT INTO public.nf_audit (company_id, day_id, entity, entity_id, action, actor, actor_name, before, after, reason)
  VALUES (v_co, NULL, 'nf_vouchers', v_jv::text, 'UPDATE', v_rashid, public.nf_actor_name(v_co), v_before, v_after,
          'JV-000034 GF-176 lines put on Subhan Ullah (GF-176 is his; RMS client corrected by 20261203b); per CFO 03-Dec-2026');

  -- checks
  SELECT md5(string_agg(account_code || ':' || s, ',' ORDER BY account_code)) INTO v_tb_after FROM (
    SELECT l.account_code, sum(l.debit - l.credit) s FROM public.nf_voucher_legs l JOIN public.nf_vouchers v ON v.id = l.voucher_id
     WHERE v.company_id = v_co AND v.status = 'POSTED' GROUP BY 1) x;
  IF v_tb_after IS DISTINCT FROM v_tb_before THEN RAISE EXCEPTION 'a balance moved'; END IF;
  IF (SELECT count(*) FROM public.nf_voucher_legs WHERE voucher_id = v_jv AND party_id = v_ishfaq) <> 2 THEN
    RAISE EXCEPTION 'the two GF-112 lines should stay with Muhammad Ishfaq'; END IF;
  PERFORM set_config('request.jwt.claims', '', true);
END $m$;
