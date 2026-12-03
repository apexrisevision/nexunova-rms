-- ══ NexuFinance: 33 journal-voucher expense lines get the party named in their narration (20261203d) ══
-- APPLIED 03-Dec-2026 as 20261203110224, on Rashid's "list theek hai, apply karo".
-- Requested by Rashid Manzoor (CFO), 03-Dec-2026, on the review sheet NF_Untagged_Expense_Parties_03Dec2026.xlsx
-- ("list theek hai, apply karo"): every posted expense / cost / fixed-asset line with no party was listed with the party its
-- narration names; 77 lines get that party. THIS migration does the 33 on journal vouchers (no daily closing), 7 new suppliers;
-- the 44 inside closed daily closings (DC-007, DC-010, DC-012) need those days reopened, which cannot happen while DC-014
-- is open (nf_days_one_unclosed), so they follow in 20261203e (made through nf_create_party, kind supplier).
-- The other lines on the sheet stay without a party (no payee named, small site purchases, the NOC and sub-dealer lines).
-- Only party_id changes: no amount, head, date, narration or voucher. Balances and every closing stay the same.
-- Day-less journal vouchers are updated directly; lines inside a CLOSED daily closing go through the normal path, as
-- Rashid's own login for this transaction only: nf_reopen_day (with the reason) → the party → nf_close_day.
-- No guard or audit trigger is changed; nf_audit records every step.

DO $m$
DECLARE
  v_co     constant uuid := '96d210e7-e63b-4ef0-b1d0-74e622eac7ce';
  v_reason constant text := 'Rashid Manzoor (CFO), 03-Dec-2026: party named in the narration put on expense lines that had none (review sheet NF_Untagged_Expense_Parties_03Dec2026) - no amount changes';
  r record; n int; v_tb_before text; v_tb_after text; v_days_before jsonb; v_days_after jsonb; v_new int := 0; v_pid uuid;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', '315f2852-852f-4653-9253-a5a27a7828c8', 'role', 'authenticated')::text, true);
  IF public.nf_role(v_co) IS DISTINCT FROM 'director' THEN RAISE EXCEPTION 'Rashid is not an active NF director'; END IF;

  CREATE TEMP TABLE _tag (leg_id uuid PRIMARY KEY, vno text, head text, amt numeric, party text, party_id uuid) ON COMMIT DROP;
  INSERT INTO _tag (leg_id, vno, head, amt, party) VALUES
    ('d1d30752-63fb-4f42-9fa0-5a20cbb0865c'::uuid, 'JV-0018', '53500', 10000000, 'Fakhar-e-Alam'),
    ('9cf04685-0931-4a58-966c-c6631a9ee15f'::uuid, 'JV-0019', '53500', 4000000, 'Fakhar-e-Alam'),
    ('9355ddbb-8413-44d2-88d5-7b562f62a747'::uuid, 'JV-0020', '53500', 4000000, 'Fakhar-e-Alam'),
    ('891b2a71-9616-4818-82fa-711a3585db3f'::uuid, 'JV-0021', '70500', 15000, 'Kashif'),
    ('8caedaaf-03f2-45d9-9f6f-2841fca46790'::uuid, 'JV-0022', '60300', 10000, 'Waqar'),
    ('849b8997-1b55-4299-8eb6-f793cdd6fbaf'::uuid, 'JV-0023', '53100', 500000, 'Shah Khalid'),
    ('cfb20dc9-eb59-46cf-bcb1-745c3b95c208'::uuid, 'JV-0024', '53200', 100000, 'Dr Irshad'),
    ('34baae70-d6fc-467e-b03b-6399e851e21b'::uuid, 'JV-0027', '53500', 100000, 'TMA Noor Zaman'),
    ('375e3f4a-747c-4407-b48a-46be1f9f9d38'::uuid, 'JV-0028', '53200', 100000, 'Dr Irshad'),
    ('1e808733-219d-432a-8608-aa4c082bbc73'::uuid, 'JV-0031', '70500', 20000, 'RX Printings'),
    ('ef75a6ec-8781-4758-aaec-a0621dce8cc7'::uuid, 'JV-0052', '16100', 8000, 'Rashid Manzoor'),
    ('c840331b-43af-440d-a0f5-844d61413493'::uuid, 'JV-0053', '16100', 100000, 'Rashid Manzoor'),
    ('dcc352f5-9ce0-48b3-8733-0e2bcc5803f9'::uuid, 'JV-0054', '16100', 200000, 'Rashid Manzoor'),
    ('55810ccb-9b41-4b9c-85f4-9e7ed5495e14'::uuid, 'JV-0055', '53500', 100000, 'Patwari (Karkhano)'),
    ('0207dbe0-32c0-45af-b7e9-0e615f1e30eb'::uuid, 'JV-0032', '16100', 80000, 'Rashid Manzoor'),
    ('e681f922-ee2d-4342-b478-a93b15c53394'::uuid, 'JV-0030', '16100', 100000, 'Rashid Manzoor'),
    ('13f796e2-5352-49e1-abb1-2c7ea2c796ed'::uuid, 'JV-0034', '53400', 850000, 'PRF'),
    ('95ace66a-2869-4cae-ace0-dfca8628d628'::uuid, 'JV-0057', '60300', 3000, 'Jawad'),
    ('605ed60a-ac81-4928-ad6d-782e56de79d1'::uuid, 'JV-0035', '53200', 100000, 'Engineer Hamza'),
    ('a110477e-5645-4f18-9f0c-c2bb8f9b82bd'::uuid, 'JV-0036', '53400', 350000, 'KPRA'),
    ('23bf2b66-5eaf-4f50-9b1f-9d15019bfdea'::uuid, 'JV-0037', '53500', 375000, 'PDA'),
    ('48a7f9bc-1189-4ae5-ad88-839dbd26e9eb'::uuid, 'JV-0038', '53300', 50000, 'PDA'),
    ('36f65c14-9511-48d3-a778-dcaac05e04cb'::uuid, 'JV-0039', '60300', 1500, 'Fayyaz'),
    ('19f71bba-1698-4516-9183-98705943a495'::uuid, 'JV-0040', '60300', 28000, 'RX Printings'),
    ('91141327-5a77-4db3-b574-cb611cc52fd5'::uuid, 'JV-0042', '70500', 18250, 'Momain Photocopy'),
    ('41509416-fe85-49a5-865f-470d3a465ab8'::uuid, 'JV-0058', '60300', 3000, 'Jawad'),
    ('bee71d0b-9af4-4ec2-9935-899f8c5bd09d'::uuid, 'JV-0059', '60300', 15500, 'Jawad'),
    ('20f27f58-f8c6-4ea5-a3e3-8a1c0efedc74'::uuid, 'JV-0060', '60100', 50000, 'Asif Akhtar'),
    ('4c59e84e-7683-477f-bd07-819d74b592bc'::uuid, 'JV-0061', '60100', 50000, 'Asif Akhtar'),
    ('85dea052-0528-4f9a-8636-f9b20039f4b1'::uuid, 'JV-0043', '53100', 500000, 'Sabir Architect'),
    ('b68038ac-7bcd-446d-a041-2b6fa70d93e0'::uuid, 'JV-0062', '60100', 100000, 'Asif Akhtar'),
    ('4689cba9-76f8-4bd8-84f1-aac0df966297'::uuid, 'JV-0064', '53500', 20000, 'Waqar Ahmed'),
    ('5a95d8c7-5d9a-4091-84a0-71e8863eedf3'::uuid, 'JV-000022', '53300', 1242330, 'PDA');

  -- the state this was written against: each line still has no party, on the head and amount on the sheet
  SELECT count(*) INTO n FROM _tag t JOIN public.nf_voucher_legs l ON l.id = t.leg_id JOIN public.nf_vouchers v ON v.id = l.voucher_id
   WHERE l.company_id = v_co AND l.party_id IS NULL AND l.account_code = t.head AND l.debit - l.credit = t.amt AND v.voucher_no = t.vno AND v.status = 'POSTED';
  IF n <> 33 THEN RAISE EXCEPTION 'only % of 33 lines are as on the sheet', n; END IF;

  SELECT md5(string_agg(account_code || ':' || s, ',' ORDER BY account_code)) INTO v_tb_before FROM (
    SELECT l.account_code, sum(l.debit - l.credit) s FROM public.nf_voucher_legs l JOIN public.nf_vouchers v ON v.id = l.voucher_id
     WHERE v.company_id = v_co AND v.status = 'POSTED' GROUP BY 1) x;
  SELECT jsonb_object_agg(closing_no, jsonb_build_array(close_cash, close_petty, close_bank, status)) INTO v_days_before FROM public.nf_days WHERE company_id = v_co;

  -- the parties: an existing one by its name (as nf_parties normalizes it), else a new supplier
  FOR r IN SELECT DISTINCT party FROM _tag ORDER BY 1 LOOP
    SELECT id INTO v_pid FROM public.nf_parties
     WHERE company_id = v_co AND normalized_name = lower(regexp_replace(btrim(r.party), '\s+', ' ', 'g'));
    IF v_pid IS NULL THEN
      v_pid := (public.nf_create_party(v_co, r.party, 'supplier')->>'id')::uuid;
      v_new := v_new + 1;
    END IF;
    UPDATE _tag SET party_id = v_pid WHERE party = r.party;
  END LOOP;
  IF v_new <> 7 THEN RAISE EXCEPTION '% new parties, 7 expected', v_new; END IF;

  -- day-less journal vouchers
  UPDATE public.nf_voucher_legs l SET party_id = t.party_id FROM _tag t JOIN public.nf_vouchers v ON true
   WHERE l.id = t.leg_id AND v.id = l.voucher_id AND v.day_id IS NULL AND l.party_id IS NULL;

  -- closed days: reopen, tag, close
  FOR r IN SELECT DISTINCT v.day_id FROM _tag t JOIN public.nf_voucher_legs l ON l.id = t.leg_id JOIN public.nf_vouchers v ON v.id = l.voucher_id
            WHERE v.day_id IS NOT NULL LOOP
    IF (SELECT status FROM public.nf_days WHERE id = r.day_id) = 'CLOSED' THEN
      PERFORM public.nf_reopen_day(r.day_id, v_reason, (SELECT version FROM public.nf_days WHERE id = r.day_id));
      UPDATE public.nf_voucher_legs l SET party_id = t.party_id FROM _tag t
       WHERE l.id = t.leg_id AND l.party_id IS NULL AND l.voucher_id IN (SELECT id FROM public.nf_vouchers WHERE day_id = r.day_id);
      PERFORM public.nf_close_day(r.day_id, (SELECT version FROM public.nf_days WHERE id = r.day_id), (SELECT variance_reason FROM public.nf_days WHERE id = r.day_id));
    ELSE
      UPDATE public.nf_voucher_legs l SET party_id = t.party_id FROM _tag t
       WHERE l.id = t.leg_id AND l.party_id IS NULL AND l.voucher_id IN (SELECT id FROM public.nf_vouchers WHERE day_id = r.day_id);
    END IF;
  END LOOP;

  -- checks
  SELECT count(*) INTO n FROM _tag t JOIN public.nf_voucher_legs l ON l.id = t.leg_id WHERE l.party_id = t.party_id;
  IF n <> 33 THEN RAISE EXCEPTION 'only % of 33 lines tagged', n; END IF;
  SELECT md5(string_agg(account_code || ':' || s, ',' ORDER BY account_code)) INTO v_tb_after FROM (
    SELECT l.account_code, sum(l.debit - l.credit) s FROM public.nf_voucher_legs l JOIN public.nf_vouchers v ON v.id = l.voucher_id
     WHERE v.company_id = v_co AND v.status = 'POSTED' GROUP BY 1) x;
  IF v_tb_after IS DISTINCT FROM v_tb_before THEN RAISE EXCEPTION 'a balance moved'; END IF;
  SELECT jsonb_object_agg(closing_no, jsonb_build_array(close_cash, close_petty, close_bank, status)) INTO v_days_after FROM public.nf_days WHERE company_id = v_co;
  IF v_days_after IS DISTINCT FROM v_days_before THEN RAISE EXCEPTION 'a closing moved: % -> %', v_days_before, v_days_after; END IF;
  PERFORM set_config('request.jwt.claims', '', true);
  RAISE NOTICE '% lines tagged, % new suppliers', n, v_new;
END $m$;
