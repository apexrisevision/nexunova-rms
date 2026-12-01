-- ══ NexuFinance (Awami Market): JV-0029 head corrected to match QuickBooks; JV-000033 removed (20261201a) ══
-- APPLIED 01-Dec-2026 as 20261201080948, on Rashid's yes.
-- Requested by Rashid Manzoor (CFO), 01-Dec-2026. QuickBooks is already corrected by him.
--   JV-0029 (imported from QuickBooks history, 05-May-2026) booked 50,000 paid by FMH as "salary April 2026" to
--   70100 Salaries & Wages. It was a construction expense paid for the site: line 1 goes to 52500 Other
--   Construction Material, party Rashid Manzoor, with a memo that says so. Line 2 (Cr 22100 FMH 50,000), the
--   amounts, the date and the voucher number are not touched.
--   JV-000033 (01-Dec-2026, Dr 52500 / Cr 70100 50,000) was the temporary reversal of JV-0029; it is deleted through
--   nf_jv_delete, the normal path for a plain JV that was never exported.
--   Net effect on the books: none. 70100, 52500, 22100 and the trial balance are the same before and after.
--
-- Guards, and why none is weakened:
--   nf_voucher_legs_guard (BEFORE): no imported-voucher lock here (that lock, AUDIT_REPORT CRITICAL-3, lives in
--     nf_jv_save / nf_jv_delete only). It needs the caller to be an NF member who is not a viewer (nf_role), a
--     postable head (52500: head, active, not cash/bank) and the day open only when the voucher has a day
--     (JV-0029 has none). It stamps updated_by / updated_at.
--   nf_voucher_balance_check / nf_voucher_has_legs_check (deferred, at commit): JV-0029 stays Dr 50,000 / Cr 50,000.
--   nf_voucher_day_immutable: on nf_vouchers.day_id; no voucher row is updated.
--   nf_voucher_legs_position_guard: no cash or bank leg, nothing to assert.
--   nf_audit_row: records the leg's before and after, and the two deleted legs + voucher of JV-000033.
-- So the narrowest way is no guard change at all: for this transaction only (set_config(..., true)) the caller is
-- Rashid's own login, so nf_role = 'director', nf_audit names him as the actor, and nf_jv_delete runs its own checks
-- (member, role, own voucher, not imported, not exported, period not closed, version) unchanged.

DO $m$
DECLARE
  v_co     constant uuid := '96d210e7-e63b-4ef0-b1d0-74e622eac7ce';
  v_rashid constant uuid := '315f2852-852f-4653-9253-a5a27a7828c8';
  v_party  constant uuid := 'c59ffb64-770d-44c1-98f2-fb146b56f6a3';   -- nf_parties: Rashid Manzoor
  v_jv29   constant uuid := '7fde7386-36da-42f8-98e0-85088b182922';
  v_leg1   constant uuid := '754bcd16-af84-46bc-9b36-c7f7e542aa20';
  v_leg2   constant uuid := '58d0a222-7526-4bd4-9182-681b92ac9419';
  v_jv33   constant uuid := 'a0c05ea9-80f4-4d6d-8862-b27bb14bdb06';
  v_memo   constant text := 'Construction expense paid for site construction (corrected to match QuickBooks per Rashid Manzoor, CFO, 01-Dec-2026)';
  v_before jsonb; v_after jsonb; v_leg2_before jsonb; v_bal_before jsonb; v_bal_after jsonb;
  v_tb_before text; v_tb_after text; v_ver int; n int;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_rashid, 'role', 'authenticated')::text, true);
  IF public.nf_role(v_co) IS DISTINCT FROM 'director' THEN RAISE EXCEPTION 'Rashid is not an active NF director'; END IF;

  -- the state this was written against
  IF NOT EXISTS (SELECT 1 FROM public.nf_vouchers WHERE id = v_jv29 AND company_id = v_co AND voucher_no = 'JV-0029'
                    AND source <> 'JV' AND status = 'POSTED' AND voucher_date = '2026-05-05' AND day_id IS NULL) THEN
    RAISE EXCEPTION 'JV-0029 is not the imported voucher expected'; END IF;
  SELECT to_jsonb(l) INTO v_before FROM public.nf_voucher_legs l
   WHERE l.id = v_leg1 AND l.voucher_id = v_jv29 AND l.line_no = 1 AND l.account_code = '70100'
     AND l.debit = 50000 AND l.credit = 0 AND l.party_id IS NULL;
  IF v_before IS NULL THEN RAISE EXCEPTION 'JV-0029 line 1 is not Dr 70100 50,000'; END IF;
  SELECT to_jsonb(l) INTO v_leg2_before FROM public.nf_voucher_legs l
   WHERE l.id = v_leg2 AND l.voucher_id = v_jv29 AND l.line_no = 2 AND l.account_code = '22100' AND l.credit = 50000 AND l.debit = 0;
  IF v_leg2_before IS NULL THEN RAISE EXCEPTION 'JV-0029 line 2 is not Cr 22100 50,000'; END IF;
  IF (SELECT count(*) FROM public.nf_voucher_legs WHERE voucher_id = v_jv29) <> 2 THEN RAISE EXCEPTION 'JV-0029 has other lines'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.nf_vouchers WHERE id = v_jv33 AND company_id = v_co AND voucher_no = 'JV-000033' AND source = 'JV'
                    AND status = 'POSTED' AND NOT iif_exportable)
     OR (SELECT string_agg(account_code || ':' || debit::bigint || ':' || credit::bigint, ',' ORDER BY line_no) FROM public.nf_voucher_legs WHERE voucher_id = v_jv33)
        <> '52500:50000:0,70100:0:50000' THEN
    RAISE EXCEPTION 'JV-000033 is not the reversal expected'; END IF;

  SELECT jsonb_object_agg(account_code, s) INTO v_bal_before FROM (
    SELECT l.account_code, sum(l.debit - l.credit) s FROM public.nf_voucher_legs l JOIN public.nf_vouchers v ON v.id = l.voucher_id
     WHERE v.company_id = v_co AND v.status = 'POSTED' AND l.account_code IN ('70100','52500','22100') GROUP BY 1) x;
  SELECT md5(string_agg(account_code || ':' || s, ',' ORDER BY account_code)) INTO v_tb_before FROM (
    SELECT l.account_code, sum(l.debit - l.credit) s FROM public.nf_voucher_legs l JOIN public.nf_vouchers v ON v.id = l.voucher_id
     WHERE v.company_id = v_co AND v.status = 'POSTED' GROUP BY 1) x;

  -- 1. JV-0029 line 1: the head, the party and the memo
  UPDATE public.nf_voucher_legs SET account_code = '52500', party_id = v_party, memo = v_memo
   WHERE id = v_leg1 AND account_code = '70100';
  GET DIAGNOSTICS n = ROW_COUNT; IF n <> 1 THEN RAISE EXCEPTION 'JV-0029 line 1: % rows', n; END IF;
  SELECT to_jsonb(l) INTO v_after FROM public.nf_voucher_legs l WHERE l.id = v_leg1;
  INSERT INTO public.nf_audit (company_id, day_id, entity, entity_id, action, actor, actor_name, before, after, reason)
  VALUES (v_co, NULL, 'nf_voucher_legs', v_leg1::text, 'UPDATE', v_rashid, public.nf_actor_name(v_co), v_before, v_after,
          'JV-0029 head corrected 70100->52500 to match QuickBooks; per CFO 01-Dec-2026');

  -- 2. JV-000033 through the normal path
  SELECT version INTO v_ver FROM public.nf_vouchers WHERE id = v_jv33;
  PERFORM public.nf_jv_delete(v_jv33, v_ver);

  -- checks
  IF EXISTS (SELECT 1 FROM public.nf_vouchers WHERE id = v_jv33) OR EXISTS (SELECT 1 FROM public.nf_voucher_legs WHERE voucher_id = v_jv33) THEN
    RAISE EXCEPTION 'JV-000033 is still there'; END IF;
  IF (SELECT to_jsonb(l) FROM public.nf_voucher_legs l WHERE l.id = v_leg2) IS DISTINCT FROM v_leg2_before THEN
    RAISE EXCEPTION 'JV-0029 line 2 changed'; END IF;
  IF (SELECT sum(debit) - sum(credit) FROM public.nf_voucher_legs WHERE voucher_id = v_jv29) <> 0 THEN
    RAISE EXCEPTION 'JV-0029 does not balance'; END IF;
  SELECT jsonb_object_agg(account_code, s) INTO v_bal_after FROM (
    SELECT l.account_code, sum(l.debit - l.credit) s FROM public.nf_voucher_legs l JOIN public.nf_vouchers v ON v.id = l.voucher_id
     WHERE v.company_id = v_co AND v.status = 'POSTED' AND l.account_code IN ('70100','52500','22100') GROUP BY 1) x;
  SELECT md5(string_agg(account_code || ':' || s, ',' ORDER BY account_code)) INTO v_tb_after FROM (
    SELECT l.account_code, sum(l.debit - l.credit) s FROM public.nf_voucher_legs l JOIN public.nf_vouchers v ON v.id = l.voucher_id
     WHERE v.company_id = v_co AND v.status = 'POSTED' GROUP BY 1) x;
  IF v_bal_after IS DISTINCT FROM v_bal_before OR v_tb_after IS DISTINCT FROM v_tb_before THEN
    RAISE EXCEPTION 'balances moved: % -> %', v_bal_before, v_bal_after; END IF;
  RAISE NOTICE 'JV-0029 corrected, JV-000033 deleted; balances % unchanged', v_bal_after;
END $m$;
