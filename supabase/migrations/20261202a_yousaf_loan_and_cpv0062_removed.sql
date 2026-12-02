-- ══ NexuFinance (Awami Market): CRV-0054 (Yousaf loan 1,52,000) and CPV-0062 (1,50,000) deleted; 2,000 kept in cash (20261202a) ══
-- APPLIED 02-Dec-2026 as 20261202130904, on Rashid's yes.
-- Requested by Rashid Manzoor (CFO), 02-Dec-2026: "Loan received from Syed Yousaf Shah (cash, 29-Oct) 152000 isay remove
-- karo aur advance salary b is k against 05-Oct CPV-0062 ... 1,50,000 isay hatao. ye dono entries complty delete karo
-- 2000 cash mai le jao filhal phir adjust kartay hain". The 2,000 stays against Syed Yousaf Shah (his choice).
--   CRV-000055 (manual CRV-0054, 29-Oct): Dr 10100 Cash 152,000 / Cr 12610 Syed Yousaf Shah 152,000     → deleted
--   CPV-000062 (manual CPV-0062, 05-Oct): Dr 52500 (was 70100 until 01-Dec) 150,000 / Cr 10100 Cash 150,000 → deleted
--   new CRV (manual CRV-0054, the number the deleted loan voucher frees; a day cannot close without one), 29-Oct: Dr 10100 Cash 2,000 / Cr 12610 Syed Yousaf Shah 2,000 — so the cash of closing DC-007 and of every
--   closing after it is unchanged.
-- Both are daily-closing lines of DC-007 (business date 05-Oct, CLOSED). The normal path is used, as Rashid's own
-- login for this transaction only: nf_reopen_day (with the reason) → nf_delete_line ×2 → nf_save_line → nf_close_day.
-- No guard or audit trigger is changed; nf_audit records every step.

DO $m$
DECLARE
  v_co     constant uuid := '96d210e7-e63b-4ef0-b1d0-74e622eac7ce';
  v_rashid constant uuid := '315f2852-852f-4653-9253-a5a27a7828c8';
  v_day    constant uuid := 'e4da11d4-89d7-43ae-b502-255be2e939a6';   -- DC-007
  v_crv    constant uuid := '9b9e88ea-3f3a-4376-9648-2fd786676f39';   -- CRV-000055 / CRV-0054
  v_crv_l1 constant uuid := '5abe3337-16c7-460f-8ab9-50915b257d01';
  v_cpv    constant uuid := '7e52f2b9-e497-4b98-a859-a70f5996c475';   -- CPV-000062 / CPV-0062
  v_cpv_l1 constant uuid := '1b2c1b3b-b9ad-4ff5-8a91-86d7598a00d9';
  v_reason constant text := 'Rashid Manzoor (CFO), 02-Dec-2026: CRV-0054 (loan received from Syed Yousaf Shah 1,52,000, 29-Oct) and CPV-0062 (1,50,000, 05-Oct) deleted; the 2,000 difference kept in cash against Syed Yousaf Shah until adjusted';
  v_desc   constant text := 'Syed Yousaf Shah - 2,000 kept in cash (balance of CRV-0054 1,52,000 less CPV-0062 1,50,000, both deleted 02-Dec-2026 per Rashid Manzoor, CFO; to be adjusted)';
  v_d public.nf_days; v_crv_row public.nf_vouchers; v_new uuid; n int;
  v_before jsonb; v_after jsonb; v_days_before jsonb; v_days_after jsonb;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_rashid, 'role', 'authenticated')::text, true);
  IF public.nf_role(v_co) IS DISTINCT FROM 'director' THEN RAISE EXCEPTION 'Rashid is not an active NF director'; END IF;

  -- the state this was written against
  SELECT * INTO v_d FROM public.nf_days WHERE id = v_day AND company_id = v_co AND closing_no = 'DC-007' AND status = 'CLOSED';
  IF NOT FOUND THEN RAISE EXCEPTION 'DC-007 is not the closed day expected'; END IF;
  SELECT * INTO v_crv_row FROM public.nf_vouchers WHERE id = v_crv AND day_id = v_day AND voucher_no = 'CRV-000055' AND manual_no = 'CRV-0054' AND status = 'POSTED';
  IF NOT FOUND THEN RAISE EXCEPTION 'CRV-0054 is not where expected'; END IF;
  IF (SELECT string_agg(account_code || ':' || debit::bigint || ':' || credit::bigint || ':' || COALESCE(party_id::text, '-'), ',' ORDER BY line_no)
        FROM public.nf_voucher_legs WHERE voucher_id = v_crv) <> '12610:0:152000:65734816-46b5-46d6-8df6-72d43d1372d2,10100:152000:0:-' THEN
    RAISE EXCEPTION 'CRV-0054 legs are not Dr Cash / Cr Syed Yousaf Shah 1,52,000'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.nf_vouchers WHERE id = v_cpv AND day_id = v_day AND voucher_no = 'CPV-000062' AND manual_no = 'CPV-0062' AND status = 'POSTED')
     OR (SELECT string_agg(account_code || ':' || debit::bigint || ':' || credit::bigint, ',' ORDER BY line_no)
           FROM public.nf_voucher_legs WHERE voucher_id = v_cpv) <> '52500:150000:0,10100:0:150000' THEN
    RAISE EXCEPTION 'CPV-0062 is not Dr 52500 / Cr Cash 1,50,000'; END IF;
  IF EXISTS (SELECT 1 FROM public.nf_iif_batch_vouchers WHERE voucher_id IN (v_crv, v_cpv)) THEN RAISE EXCEPTION 'already exported'; END IF;

  SELECT jsonb_object_agg(account_code, s) INTO v_before FROM (
    SELECT l.account_code, sum(l.debit - l.credit) s FROM public.nf_voucher_legs l JOIN public.nf_vouchers v ON v.id = l.voucher_id
     WHERE v.company_id = v_co AND v.status = 'POSTED' AND l.account_code IN ('10100','12610','52500') GROUP BY 1) x;
  SELECT jsonb_object_agg(closing_no, jsonb_build_array(close_cash, close_petty, close_bank, status)) INTO v_days_before
    FROM public.nf_days WHERE company_id = v_co;

  -- reopen DC-007 with the reason, take both lines out, put the 2,000 in, close it again
  PERFORM public.nf_reopen_day(v_day, v_reason, v_d.version);
  PERFORM public.nf_delete_line(v_crv_l1, (SELECT version FROM public.nf_vouchers WHERE id = v_crv));
  PERFORM public.nf_delete_line(v_cpv_l1, (SELECT version FROM public.nf_vouchers WHERE id = v_cpv));
  PERFORM public.nf_save_line(v_day, NULL, 'IN', 'CRV-0054', v_desc, '12610', 'P-W', 'Cash', 2000, NULL, 'Syed Yousaf Shah');
  SELECT id INTO v_new FROM public.nf_vouchers WHERE day_id = v_day AND narration = v_desc AND created_at >= now();
  IF v_new IS NULL THEN RAISE EXCEPTION 'the 2,000 line was not saved'; END IF;
  -- dated and placed where the loan was
  UPDATE public.nf_vouchers SET voucher_date = v_crv_row.voucher_date, real_date = v_crv_row.real_date, sort = v_crv_row.sort
   WHERE id = v_new;
  PERFORM public.nf_close_day(v_day, (SELECT version FROM public.nf_days WHERE id = v_day), NULL);

  -- checks
  IF EXISTS (SELECT 1 FROM public.nf_vouchers WHERE id IN (v_crv, v_cpv)) THEN RAISE EXCEPTION 'a deleted voucher is still there'; END IF;
  IF (SELECT string_agg(l.account_code || ':' || l.debit::bigint || ':' || l.credit::bigint || ':' || COALESCE(l.party_id::text, '-'), ',' ORDER BY l.line_no)
        FROM public.nf_voucher_legs l WHERE l.voucher_id = v_new) <> '12610:0:2000:65734816-46b5-46d6-8df6-72d43d1372d2,10100:2000:0:-' THEN
    RAISE EXCEPTION 'the 2,000 voucher is not Dr Cash / Cr Syed Yousaf Shah'; END IF;
  SELECT jsonb_object_agg(account_code, s) INTO v_after FROM (
    SELECT l.account_code, sum(l.debit - l.credit) s FROM public.nf_voucher_legs l JOIN public.nf_vouchers v ON v.id = l.voucher_id
     WHERE v.company_id = v_co AND v.status = 'POSTED' AND l.account_code IN ('10100','12610','52500') GROUP BY 1) x;
  SELECT jsonb_object_agg(closing_no, jsonb_build_array(close_cash, close_petty, close_bank, status)) INTO v_days_after
    FROM public.nf_days WHERE company_id = v_co;
  IF (v_after->>'10100')::numeric <> (v_before->>'10100')::numeric
     OR (v_after->>'12610')::numeric <> (v_before->>'12610')::numeric + 150000
     OR (v_after->>'52500')::numeric <> (v_before->>'52500')::numeric - 150000 THEN
    RAISE EXCEPTION 'balances: % -> %', v_before, v_after; END IF;
  IF v_days_after IS DISTINCT FROM v_days_before THEN
    RAISE EXCEPTION 'a closing moved: % -> %', v_days_before, v_days_after; END IF;
  IF (SELECT sum(l.debit) - sum(l.credit) FROM public.nf_voucher_legs l JOIN public.nf_vouchers v ON v.id = l.voucher_id
       WHERE v.company_id = v_co AND v.status = 'POSTED') <> 0 THEN RAISE EXCEPTION 'trial balance does not balance'; END IF;
  RAISE NOTICE 'done: % -> %', v_before, v_after;
END $m$;
