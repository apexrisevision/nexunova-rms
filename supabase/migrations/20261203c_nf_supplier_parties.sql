-- ══ NexuFinance: suppliers are parties of their own kind; Party Ledgers shows paid and balance apart (20261203c) ══
-- APPLIED 03-Dec-2026 as 20261203105437, on Rashid's yes.
-- Requested by Rashid Manzoor (CFO), 03-Dec-2026: "suppliers ko bhi parties mai add karo".
-- What was found: the payees of expenses ARE parties already (Nomi Steel, Khyber Traders, Dr Irshad, PDA, ...), but
-- nf_save_line and nf_jv_save made every new party a 'customer', so on Party Ledgers they read "Client", and a supplier
-- paid 14,000 read "They owe us 14,000".
--   1. nf_party_kind_for_head: the kind a NEW party gets from the head it is first used on — token / refund / income
--      heads → customer, 12200 Staff Advances and 70100 Salaries → staff, cost / expense / fixed-asset heads → supplier, anything else → other.
--      nf_save_line and nf_jv_save call it in place of the fixed 'customer'. Nothing else in either function changes.
--   2. The existing parties put right (kind only; no voucher, leg or amount changes; nf_audit records each):
--        every 'customer' whose entries are ALL on cost / expense / fixed-asset heads → supplier, except the staff below
--        staff: Sharose, Sajawal, Tanvir, Nimra, Umer Khitab, Umar Khitab, Engineer Hamza, Wasi
--        Karkhano Landlord - Nasir / Saqib → supplier (rent and deposit); Rashid Manzoor → director
--      Clients (token money), FMH / KBH, Naeem Hussain and the parties with no entries are not touched.
--   3. nf_get_party_balances also returns, per party:
--        paid     = what was paid on cost / expense / fixed-asset heads (debit − credit)
--        balance  = what is still open on advances, deposits, loans, token money and group accounts (debit − credit):
--                   > 0 the party owes us, < 0 we owe the party / hold its advance
--      debit and credit stay the totals over every head. Same roles and grants as before.

CREATE OR REPLACE FUNCTION public.nf_party_kind_for_head(p_company_id uuid, p_head text)
 RETURNS text
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
  SELECT CASE
    WHEN p_head IN ('21100', '21150', '21200', '21300') OR a.qb_type = 'Income' THEN 'customer'
    WHEN p_head IN ('12200', '70100') THEN 'staff'
    WHEN a.qb_type IN ('Cost of Goods Sold', 'Expense', 'Fixed Asset', 'Other Asset') THEN 'supplier'
    ELSE 'other' END
    FROM (SELECT 1) one LEFT JOIN public.nf_accounts a ON a.company_id = p_company_id AND a.code = p_head;
$function$;
REVOKE ALL ON FUNCTION public.nf_party_kind_for_head(uuid, text) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.nf_save_line(p_day_id uuid, p_line_id uuid, p_side text, p_voucher_no text, p_description text, p_head text, p_floor text, p_via text, p_amount numeric, p_version integer, p_party_name text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_company uuid := public.nf_day_company(p_day_id);
  v_via_code text;
  v_type text;
  v_manual text := upper(btrim(COALESCE(p_voucher_no, '')));
  v_system text;
  v_existing_head public.nf_voucher_legs;
  v_existing_via  public.nf_voucher_legs;
  v_voucher public.nf_vouchers;
  v_new_id uuid;
  v_bdate date;
  v_sort integer;
  v_party_id uuid;
  v_requires_party boolean;
  v_exported_at timestamptz;
  v_dup jsonb; v_old_narr text; v_old_amt numeric;  -- 20261119b
BEGIN
  PERFORM public.nf_require_role(v_company, ARRAY['accountant','director']);
  PERFORM public.nf_assert_cash_box(v_company, p_via);  -- own cash box (20261118i)
  IF p_side IS NULL OR p_side NOT IN ('IN','OUT') THEN RAISE EXCEPTION 'NF:SIDE_REQUIRED'; END IF;
  IF p_head  IS NULL OR btrim(p_head)  = '' THEN RAISE EXCEPTION 'NF:HEAD_REQUIRED';  END IF;
  IF p_floor IS NULL OR btrim(p_floor) = '' THEN RAISE EXCEPTION 'NF:FLOOR_REQUIRED'; END IF;
  IF p_via   IS NULL OR btrim(p_via)   = '' THEN RAISE EXCEPTION 'NF:VIA_REQUIRED';   END IF;
  IF p_via NOT IN ('Cash','Petty','Bank') THEN RAISE EXCEPTION 'NF:VIA_UNKNOWN' USING DETAIL = p_via; END IF;
  PERFORM public.nf_check_amount(p_amount, 'amount', false);
  IF p_amount <= 0 THEN RAISE EXCEPTION 'NF:AMOUNT_NOT_POSITIVE'; END IF;

  -- The voucher's TYPE follows from its side and via; the system number
  -- carries it. p_voucher_no is the MANUAL (paper) number: blank, or only
  -- the type prefix the screen pre-fills ("CPV-"), means not written yet.
  v_type := CASE WHEN p_side = 'IN' THEN CASE WHEN p_via = 'Bank' THEN 'BRV' ELSE 'CRV' END
                 ELSE CASE WHEN p_via = 'Bank' THEN 'BPV' ELSE 'CPV' END END;
  IF v_manual = '' OR v_manual ~ '^(CRV|BRV|CPV|BPV)-?$' THEN v_manual := NULL; END IF;

  SELECT requires_party INTO v_requires_party FROM public.nf_accounts WHERE company_id = v_company AND code = btrim(p_head);
  IF NULLIF(btrim(p_party_name), '') IS NOT NULL THEN
    -- an explicit, deliberate choice — resolve an existing party by name/
    -- alias, or create a new one. Applies whether or not the head actually
    -- requires a party: a caller that bothered to pass one meant it.
    v_party_id := public.nf_resolve_party(v_company, p_party_name);
    IF v_party_id IS NULL THEN
      v_party_id := (public.nf_create_party(v_company, p_party_name, public.nf_party_kind_for_head(v_company, btrim(p_head)))->>'id')::uuid;  -- 20261203c
    END IF;
  ELSIF v_requires_party AND NULLIF(btrim(p_description), '') IS NOT NULL THEN
    -- no explicit name — match the description against something already
    -- registered, never mint a new party from unattended free text (see
    -- header). NULL here just means NF:PARTY_REQUIRED fires below, same as
    -- if no description had been typed at all.
    v_party_id := public.nf_resolve_party(v_company, p_description);
  END IF;

  SELECT a.code INTO v_via_code FROM public.nf_accounts a WHERE a.company_id = v_company AND a.via = p_via;
  IF NOT FOUND THEN RAISE EXCEPTION 'NF:VIA_NOT_CONFIGURED' USING DETAIL = p_via; END IF;

  SELECT business_date INTO v_bdate FROM public.nf_days WHERE id = p_day_id;

  IF p_line_id IS NOT NULL THEN
    SELECT * INTO v_existing_head FROM public.nf_voucher_legs WHERE id = p_line_id AND line_no = 1;
    IF NOT FOUND THEN RAISE EXCEPTION 'NF:LINE_NOT_FOUND'; END IF;
    SELECT * INTO v_voucher FROM public.nf_vouchers WHERE id = v_existing_head.voucher_id AND day_id = p_day_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'NF:LINE_NOT_FOUND'; END IF;
    PERFORM public.nf_assert_own_voucher(v_voucher.id);  -- only its own entrant edits it (20261118i)
    -- the system number is permanent and names the type
    IF upper(split_part(v_voucher.voucher_no, '-', 1)) <> v_type THEN
      RAISE EXCEPTION 'NF:VOUCHER_TYPE_FIXED'
        USING DETAIL = json_build_object('voucher', v_voucher.voucher_no, 'is', upper(split_part(v_voucher.voucher_no, '-', 1)), 'asked', v_type)::text,
              HINT   = 'A saved voucher keeps its type. Delete it and enter it again as the other type.';
    END IF;
  END IF;

  -- the other login may already have booked this (20261119b): refuse the same cheque / reference / token
  v_dup := public.nf_dup_check(v_company, p_side, p_via, btrim(p_head), p_amount, p_description, p_party_name, v_bdate, v_voucher.id);
  IF jsonb_array_length(v_dup->'block') > 0 THEN
    RAISE EXCEPTION 'NF:DUPLICATE_ENTRY' USING DETAIL = (v_dup->'block'->0)::text;
  END IF;
  -- an edited token line first gives back what it had put on the RMS hold (20261119b)
  IF p_line_id IS NOT NULL AND v_existing_head.account_code = '21100' THEN
    v_old_narr := v_voucher.narration; v_old_amt := v_existing_head.debit + v_existing_head.credit;
  END IF;

  -- a manual number is never repeated within its type — checked here for a
  -- clear message; nf_vouchers_manual_unique is the backstop under a race
  IF v_manual IS NOT NULL THEN
    DECLARE v_used public.nf_vouchers; BEGIN
      SELECT * INTO v_used FROM public.nf_vouchers x
       WHERE x.company_id = v_company AND x.manual_no = v_manual
         AND upper(split_part(x.voucher_no, '-', 1)) = v_type
         AND x.id IS DISTINCT FROM v_voucher.id
       LIMIT 1;
      IF FOUND THEN
        RAISE EXCEPTION 'NF:DUPLICATE_VOUCHER'
          USING DETAIL = (CASE WHEN public.nf_member_cash_box(v_company) = 'Petty' AND v_used.created_by IS DISTINCT FROM auth.uid() THEN json_build_object('voucher', v_manual, 'by', 'Head Office', 'hidden', true)::text ELSE json_build_object('voucher', v_manual, 'used_on', v_used.voucher_date, 'system_no', v_used.voucher_no,
            'by', (SELECT m.display_name FROM public.nf_members m WHERE m.company_id = v_used.company_id AND m.user_id = v_used.created_by))::text END);
      END IF;
    END;
  END IF;

  IF p_line_id IS NULL THEN
    v_system := public.nf__next_voucher_no(v_company, v_type);
    SELECT COALESCE(max(sort), 0) + 1 INTO v_sort FROM public.nf_vouchers WHERE day_id = p_day_id;
    v_new_id := public.nf_post_voucher(v_company, p_day_id, v_system, v_bdate, p_description, v_sort,
      CASE WHEN p_side = 'IN' THEN
        jsonb_build_array(
          jsonb_build_object('account_code', btrim(p_head), 'floor_code', btrim(p_floor), 'party_id', v_party_id::text, 'credit', p_amount),
          jsonb_build_object('account_code', v_via_code,     'floor_code', btrim(p_floor), 'debit',  p_amount))
      ELSE
        jsonb_build_array(
          jsonb_build_object('account_code', btrim(p_head), 'floor_code', btrim(p_floor), 'party_id', v_party_id::text, 'debit',  p_amount),
          jsonb_build_object('account_code', v_via_code,     'floor_code', btrim(p_floor), 'credit', p_amount))
      END);
    IF v_manual IS NOT NULL THEN
      BEGIN
        UPDATE public.nf_vouchers SET manual_no = v_manual WHERE id = v_new_id;
      EXCEPTION WHEN unique_violation THEN
        RAISE EXCEPTION 'NF:DUPLICATE_VOUCHER' USING DETAIL = json_build_object('voucher', v_manual)::text;
      END;
    END IF;
  ELSE
    SELECT b.exported_at INTO v_exported_at FROM public.nf_iif_batch_vouchers b
     WHERE b.voucher_id = v_voucher.id ORDER BY b.exported_at DESC LIMIT 1;
    IF v_exported_at IS NOT NULL THEN
      RAISE EXCEPTION 'NF:VOUCHER_ALREADY_EXPORTED'
        USING DETAIL = json_build_object('voucher', v_voucher.voucher_no, 'exported_at', v_exported_at)::text;
    END IF;

    PERFORM public.nf_check_version(p_version, v_voucher.version);
    SELECT * INTO v_existing_via FROM public.nf_voucher_legs WHERE voucher_id = v_voucher.id AND line_no = 2;

    BEGIN
      UPDATE public.nf_vouchers
         SET manual_no = v_manual, narration = NULLIF(btrim(p_description), ''),
             version = version + 1, updated_by = auth.uid(), updated_at = now()
       WHERE id = v_voucher.id;
    EXCEPTION WHEN unique_violation THEN
      RAISE EXCEPTION 'NF:DUPLICATE_VOUCHER' USING DETAIL = json_build_object('voucher', v_manual)::text;
    END;

    -- p_party_name/description NULL, or no match found, must not erase a
    -- party set by an earlier save — only overwrite when this save
    -- actually resolved one.
    IF p_side = 'IN' THEN
      UPDATE public.nf_voucher_legs SET account_code = btrim(p_head), floor_code = btrim(p_floor),
        party_id = COALESCE(v_party_id, v_existing_head.party_id),
        debit = 0, credit = p_amount WHERE id = v_existing_head.id;
      UPDATE public.nf_voucher_legs SET account_code = v_via_code, floor_code = btrim(p_floor),
        debit = p_amount, credit = 0 WHERE id = v_existing_via.id;
    ELSE
      UPDATE public.nf_voucher_legs SET account_code = btrim(p_head), floor_code = btrim(p_floor),
        party_id = COALESCE(v_party_id, v_existing_head.party_id),
        debit = p_amount, credit = 0 WHERE id = v_existing_head.id;
      UPDATE public.nf_voucher_legs SET account_code = v_via_code, floor_code = btrim(p_floor),
        debit = 0, credit = p_amount WHERE id = v_existing_via.id;
    END IF;
  END IF;

  -- RMS token sync (20261119b)
  IF v_old_amt IS NOT NULL THEN
    PERFORM public._nf_rms_token_sync(v_company, v_voucher.id, v_old_narr, p_side, v_old_amt, -1);
  END IF;
  IF btrim(p_head) = '21100' THEN
    PERFORM public._nf_rms_token_sync(v_company, COALESCE(v_new_id, v_voucher.id), p_description, p_side, p_amount, 1);
  END IF;
  RETURN public.nf_day_json(p_day_id);
END
$function$;

CREATE OR REPLACE FUNCTION public.nf_jv_save(p_company_id uuid, p_voucher_no text, p_voucher_date date, p_narration text, p_legs jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_manual text := upper(btrim(COALESCE(p_voucher_no, '')));
  v_system text;
  v_id    uuid;
  v_leg   jsonb;
  v_legs  jsonb := '[]'::jsonb;
  v_name  text;
  v_party uuid;
  v_latest_closed date;
  v_used  public.nf_vouchers;
BEGIN
  PERFORM public.nf_require_role(p_company_id, ARRAY['accountant','director']);
  -- p_voucher_no is the MANUAL number (docs/PLAN.md §45); blank or only the
  -- prefix means not written yet.
  IF v_manual = '' OR v_manual ~ '^JV-?$' THEN v_manual := NULL; END IF;
  -- A journal voucher must not look like a cash-book voucher. The daily sheet
  -- owns those four prefixes; claiming one here would put a non-cash entry
  -- under a cash voucher number.
  IF v_manual ~ '^(CRV|BRV|CPV|BPV)-' THEN
    RAISE EXCEPTION 'NF:VOUCHER_PREFIX_IS_CASHBOOK' USING DETAIL = v_manual;
  END IF;

  -- Period gate, checked before any party is resolved/created below — a
  -- rejected voucher must not have a side effect. "Latest CLOSED day" is the
  -- boundary of what is already locked (nf_days_one_unclosed guarantees at
  -- most one non-CLOSED day per company, so this needs no separate "period"
  -- concept of its own).
  IF p_voucher_date IS NOT NULL THEN
    -- Pakistan's date, not the server's UTC one: between 00:00 and 05:00 PKT the
    -- two differ, and "today" on the screen was refused as a future date
    -- (docs/findings/2026-09-22-Q-jv-future-date-uses-utc.md).
    IF p_voucher_date > (now() AT TIME ZONE 'Asia/Karachi')::date THEN
      RAISE EXCEPTION 'NF:DATE_FUTURE' USING DETAIL = p_voucher_date::text;
    END IF;
    SELECT max(business_date) INTO v_latest_closed
      FROM public.nf_days WHERE company_id = p_company_id AND status = 'CLOSED';
    IF v_latest_closed IS NOT NULL AND p_voucher_date <= v_latest_closed THEN
      RAISE EXCEPTION 'NF:PERIOD_CLOSED' USING DETAIL = json_build_object('voucher_date', p_voucher_date, 'latest_closed', v_latest_closed)::text;
    END IF;
  END IF;

  -- a manual number is never repeated within JV — also before any side effect
  IF v_manual IS NOT NULL THEN
    SELECT * INTO v_used FROM public.nf_vouchers x
     WHERE x.company_id = p_company_id AND x.manual_no = v_manual
       AND upper(split_part(x.voucher_no, '-', 1)) = 'JV'
     LIMIT 1;
    IF FOUND THEN
      RAISE EXCEPTION 'NF:DUPLICATE_VOUCHER'
        USING DETAIL = (CASE WHEN public.nf_member_cash_box(p_company_id) = 'Petty' AND v_used.created_by IS DISTINCT FROM auth.uid() THEN json_build_object('voucher', v_manual, 'by', 'Head Office', 'hidden', true)::text ELSE json_build_object('voucher', v_manual, 'used_on', v_used.voucher_date, 'system_no', v_used.voucher_no)::text END);
    END IF;
  END IF;

  -- nf_post_voucher takes a party_id; the screen only knows the NAME the
  -- person picked or typed. Resolve each leg the same way nf_save_line
  -- already does (exact match after normalising, else create) so the
  -- search-first field's "add new" path produces a real party-master record
  -- here too, not a second way of spelling one. A leg that already carries a
  -- party_id is left exactly as it is.
  IF p_legs IS NOT NULL AND jsonb_typeof(p_legs) = 'array' THEN
    FOR v_leg IN SELECT * FROM jsonb_array_elements(p_legs) LOOP
      v_name := NULLIF(btrim(v_leg->>'party_name'), '');
      IF v_name IS NOT NULL AND NULLIF(v_leg->>'party_id', '') IS NULL THEN
        v_party := public.nf_resolve_party(p_company_id, v_name);
        IF v_party IS NULL THEN
          v_party := (public.nf_create_party(p_company_id, v_name, public.nf_party_kind_for_head(p_company_id, btrim(v_leg->>'account_code')))->>'id')::uuid;  -- 20261203c
        END IF;
        v_leg := (v_leg - 'party_name') || jsonb_build_object('party_id', v_party::text);
      ELSE
        v_leg := v_leg - 'party_name';
      END IF;
      v_legs := v_legs || jsonb_build_array(v_leg);
    END LOOP;
  ELSE
    v_legs := p_legs;
  END IF;

  -- the SYSTEM number (docs/PLAN.md §44/§45)
  v_system := public.nf__next_voucher_no(p_company_id, 'JV');
  -- p_day_id is NULL, always and deliberately: a JV is not a cash-book line.
  v_id := public.nf_post_voucher(p_company_id, NULL, v_system, p_voucher_date, p_narration, 0, v_legs);
  IF v_manual IS NOT NULL THEN
    BEGIN
      UPDATE public.nf_vouchers SET manual_no = v_manual WHERE id = v_id;
    EXCEPTION WHEN unique_violation THEN
      RAISE EXCEPTION 'NF:DUPLICATE_VOUCHER' USING DETAIL = json_build_object('voucher', v_manual)::text;
    END;
  END IF;

  RETURN (SELECT jsonb_build_object(
            'id', v.id, 'voucher_no', v.voucher_no, 'manual_no', v.manual_no, 'voucher_date', v.voucher_date,
            'narration', v.narration, 'status', v.status, 'version', v.version,
            'legs', COALESCE((SELECT jsonb_agg(jsonb_build_object(
                       'line_no', l.line_no, 'account_code', l.account_code, 'account_name', a.name,
                       'floor_code', l.floor_code, 'party', pt.name, 'party_id', l.party_id,
                       'debit', l.debit, 'credit', l.credit, 'memo', l.memo) ORDER BY l.line_no)
                     FROM public.nf_voucher_legs l
                     JOIN public.nf_accounts a ON a.company_id = l.company_id AND a.code = l.account_code
                     LEFT JOIN public.nf_parties pt ON pt.company_id = l.company_id AND pt.id = l.party_id
                    WHERE l.voucher_id = v.id), '[]'::jsonb))
            FROM public.nf_vouchers v WHERE v.id = v_id);
END
$function$;

CREATE OR REPLACE FUNCTION public.nf_get_party_balances(p_company_id uuid, p_as_of date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE v_out jsonb;
BEGIN
  PERFORM public.nf_require_role(p_company_id, ARRAY['accountant','director','viewer','ledger']);
  PERFORM public.nf_assert_head_office(p_company_id);  -- same as nf_get_party_statement
  -- every active party, with what is posted against it up to p_as_of (NULL = all time):
  --   debit / credit  totals over every head
  --   paid            cost / expense / fixed-asset heads, debit − credit (20261203c)
  --   balance         advances, deposits, loans, token money, group accounts, debit − credit:
  --                   positive = the party owes us, negative = we owe the party / hold its advance
  SELECT COALESCE(jsonb_agg(jsonb_build_object(
           'id', p.id, 'name', p.name, 'kind', p.kind,
           'debit', COALESCE(t.dr, 0), 'credit', COALESCE(t.cr, 0),
           'paid', COALESCE(t.paid, 0), 'balance', COALESCE(t.bal, 0),
           'entries', COALESCE(t.n, 0), 'last_date', t.last_date)
           ORDER BY p.name), '[]'::jsonb)
    INTO v_out
    FROM public.nf_parties p
    LEFT JOIN (SELECT l.party_id, sum(l.debit) AS dr, sum(l.credit) AS cr, count(*) AS n, max(v.voucher_date) AS last_date,
                      COALESCE(sum(l.debit - l.credit) FILTER (WHERE a.qb_type IN ('Cost of Goods Sold', 'Expense', 'Fixed Asset', 'Other Asset')), 0) AS paid,
                      COALESCE(sum(l.debit - l.credit) FILTER (WHERE a.qb_type IN ('Other Current Asset', 'Other Current Liability', 'Long Term Liability', 'Accounts Payable')), 0) AS bal
                 FROM public.nf_voucher_legs l
                 JOIN public.nf_vouchers v ON v.id = l.voucher_id
                 LEFT JOIN public.nf_accounts a ON a.company_id = l.company_id AND a.code = l.account_code
                WHERE l.company_id = p_company_id AND v.status = 'POSTED'
                  AND (p_as_of IS NULL OR v.voucher_date <= p_as_of)
                GROUP BY l.party_id) t ON t.party_id = p.id
   WHERE p.company_id = p_company_id AND p.is_active;
  RETURN v_out;
END
$function$;

-- the existing parties, as Rashid (for this transaction only) so nf_audit names him
DO $m$
DECLARE
  v_co constant uuid := '96d210e7-e63b-4ef0-b1d0-74e622eac7ce';
  n_sup int; n_staff int; n_dir int;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', '315f2852-852f-4653-9253-a5a27a7828c8', 'role', 'authenticated')::text, true);

  UPDATE public.nf_parties p SET kind = 'staff', updated_at = now(), updated_by = auth.uid()
   WHERE p.company_id = v_co AND p.kind = 'customer' AND p.name IN ('Sharose', 'Sajawal', 'Tanvir', 'Nimra', 'Umer Khitab', 'Umar Khitab', 'Engineer Hamza', 'Wasi');
  GET DIAGNOSTICS n_staff = ROW_COUNT;
  IF n_staff <> 8 THEN RAISE EXCEPTION 'staff: % of 8', n_staff; END IF;

  UPDATE public.nf_parties p SET kind = 'director', updated_at = now(), updated_by = auth.uid()
   WHERE p.company_id = v_co AND p.kind = 'customer' AND p.name = 'Rashid Manzoor';
  GET DIAGNOSTICS n_dir = ROW_COUNT;
  IF n_dir <> 1 THEN RAISE EXCEPTION 'Rashid Manzoor: % rows', n_dir; END IF;

  UPDATE public.nf_parties p SET kind = 'supplier', updated_at = now(), updated_by = auth.uid()
   WHERE p.company_id = v_co AND p.kind = 'customer'
     AND (p.name = 'Karkhano Landlord - Nasir / Saqib'
          OR (EXISTS (SELECT 1 FROM public.nf_voucher_legs l WHERE l.party_id = p.id)
              AND NOT EXISTS (SELECT 1 FROM public.nf_voucher_legs l
                                LEFT JOIN public.nf_accounts a ON a.company_id = l.company_id AND a.code = l.account_code
                               WHERE l.party_id = p.id
                                 AND a.qb_type IS DISTINCT FROM 'Cost of Goods Sold' AND a.qb_type IS DISTINCT FROM 'Expense'
                                 AND a.qb_type IS DISTINCT FROM 'Fixed Asset' AND a.qb_type IS DISTINCT FROM 'Other Asset')));
  GET DIAGNOSTICS n_sup = ROW_COUNT;

  -- no client with token money became a supplier, staff or director here (Syed Yousaf Shah was a director before)
  IF EXISTS (SELECT 1 FROM public.nf_parties p WHERE p.company_id = v_co AND (p.kind IN ('supplier', 'staff') OR p.name = 'Rashid Manzoor')
               AND EXISTS (SELECT 1 FROM public.nf_voucher_legs l WHERE l.party_id = p.id AND l.account_code IN ('21100','21150','21200','21300'))) THEN
    RAISE EXCEPTION 'a token-money party changed kind'; END IF;
  PERFORM set_config('request.jwt.claims', '', true);
  RAISE NOTICE 'suppliers %, staff %, director %', n_sup, n_staff, n_dir;
END $m$;
