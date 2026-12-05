-- ══ NexuFinance: no cash / petty / bank entry on a day while a LATER day is closed (20261205b) ══
-- Requested by Rashid Manzoor (CFO), 05-Dec-2026, after 20261205a (days open and close in any order).
-- nf_voucher_legs_guard only checked the voucher's OWN day. With an earlier day open and a later day CLOSED,
-- a cash / petty / bank entry on the earlier day changed the later day's real closing while its stored
-- snapshot (close_cash / close_petty / close_bank) stayed old, and nothing warned.
-- Now such an entry (insert, delete, or a change of account or amount on a cash / petty / bank leg) is refused
-- with NF:LATER_DAY_CLOSED while any later day is CLOSED or SUBMITTED; a director reopens that day first, and
-- closing it again takes a fresh snapshot. Other legs, and head-only edits, are not blocked.
-- No voucher, day or amount is changed. Snapshots checked on 05-Dec-2026: every closed day's stored closing
-- equals its live position.

CREATE OR REPLACE FUNCTION public.nf_voucher_legs_guard()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_company uuid := COALESCE(NEW.company_id, OLD.company_id);
  v_voucher public.nf_vouchers;
  v_status  text;
  v_role    text;
  v_acc     public.nf_accounts;
  v_later   jsonb;  -- 20261205b
BEGIN
  IF public.nf_purging(v_company) THEN RETURN COALESCE(NEW, OLD); END IF;

  IF TG_OP = 'UPDATE' AND (NEW.company_id <> OLD.company_id OR NEW.voucher_id <> OLD.voucher_id
                           OR NEW.created_by <> OLD.created_by OR NEW.created_at <> OLD.created_at) THEN
    RAISE EXCEPTION 'NF:IMMUTABLE_COLUMN';
  END IF;

  v_role := public.nf_role(v_company);
  IF v_role IS NULL OR v_role = 'viewer' THEN RAISE EXCEPTION 'NF:NOT_ALLOWED'; END IF;

  SELECT * INTO v_voucher FROM public.nf_vouchers WHERE id = COALESCE(NEW.voucher_id, OLD.voucher_id);
  IF NOT FOUND THEN RAISE EXCEPTION 'NF:VOUCHER_NOT_FOUND'; END IF;

  -- Same lock nf_lines_guard took on the day row: one writer to a given
  -- day's postings at a time, so R1/the balance check sees a consistent
  -- picture. A day-less voucher has no shared day row to serialize against;
  -- from this migration on it also can never touch cash (see below), so there
  -- is no position for two of them to race over either.
  IF v_voucher.day_id IS NOT NULL THEN
    SELECT d.status INTO v_status FROM public.nf_days d
     WHERE d.id = v_voucher.day_id AND d.company_id = v_company FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'NF:DAY_NOT_FOUND'; END IF;
    IF v_status <> 'OPEN' THEN RAISE EXCEPTION 'NF:DAY_LOCKED' USING DETAIL = v_status; END IF;

    -- 20261205b. Days open and close in any order since 20261205a, so an earlier day can be open while a
    -- later one is CLOSED (or SUBMITTED). Money moved on the earlier day changes the later day's real
    -- closing, but its stored snapshot (close_cash / close_petty / close_bank) would stay old. So a leg on a
    -- cash, petty or bank account is refused while any later day is CLOSED or SUBMITTED; reopen that day
    -- first. Only a change that moves money counts: an insert or delete of such a leg, or an update of its
    -- account or amount. A leg on any other account, or an update that leaves the money leg as it was
    -- (a head-only edit through nf_save_line rewrites both legs with the same amount), is not blocked.
    IF ((TG_OP <> 'INSERT' AND EXISTS (SELECT 1 FROM public.nf_accounts a
                                         WHERE a.company_id = v_company AND a.code = OLD.account_code AND a.via IS NOT NULL))
        OR (TG_OP <> 'DELETE' AND EXISTS (SELECT 1 FROM public.nf_accounts a
                                            WHERE a.company_id = v_company AND a.code = NEW.account_code AND a.via IS NOT NULL)))
       AND (TG_OP <> 'UPDATE' OR (NEW.account_code, NEW.debit, NEW.credit) IS DISTINCT FROM (OLD.account_code, OLD.debit, OLD.credit)) THEN
      SELECT jsonb_agg(jsonb_build_object('closing_no', x.closing_no, 'date', x.business_date, 'status', x.status) ORDER BY x.business_date)
        INTO v_later
        FROM public.nf_days x
       WHERE x.company_id = v_company AND x.business_date > v_voucher.voucher_date AND x.status IN ('CLOSED','SUBMITTED');
      IF v_later IS NOT NULL THEN
        RAISE EXCEPTION 'NF:LATER_DAY_CLOSED'
          USING DETAIL = v_later::text,
                HINT   = 'Reopen the later closed day(s) first (director), then enter this.';
      END IF;
    END IF;
  END IF;

  IF TG_OP = 'DELETE' THEN RETURN OLD; END IF;

  SELECT * INTO v_acc FROM public.nf_accounts a WHERE a.company_id = v_company AND a.code = NEW.account_code;
  -- "Postable" is not the same question as "offered in the head dropdown".
  -- A via account is never a head (R4, nf_accounts_head_not_via) but is
  -- always postable — it is the other leg of every receipt and payment and
  -- BOTH legs of a transfer. Same expression nf_accounts_tree_guard uses.
  IF NOT FOUND OR NOT v_acc.active OR NOT (v_acc.is_head OR v_acc.via IS NOT NULL) THEN
    RAISE EXCEPTION 'NF:HEAD_NOT_POSTABLE' USING DETAIL = NEW.account_code;
  END IF;

  -- THE INVARIANT. Cash, petty cash and the bank move only inside a daily
  -- closing, where nf_assert_not_negative runs and where the day's printed
  -- opening and its printed closing both see the movement. A journal voucher
  -- posts with day_id NULL (nf_jv_save, always) and must never name one.
  IF v_voucher.day_id IS NULL AND v_acc.via IS NOT NULL THEN
    RAISE EXCEPTION 'NF:CASH_VIA_DAY_ONLY'
      USING DETAIL = json_build_object('account', v_acc.code, 'name', v_acc.name, 'via', v_acc.via)::text,
            HINT   = 'Cash, petty cash and bank movements belong in the daily closing, not a journal voucher.';
  END IF;

  IF v_acc.requires_party AND NEW.party_id IS NULL THEN
    RAISE EXCEPTION 'NF:PARTY_REQUIRED' USING DETAIL = NEW.account_code;
  END IF;

  IF TG_OP = 'INSERT' THEN
    NEW.created_by := auth.uid();
    NEW.created_at := now();
  ELSE
    NEW.updated_by := auth.uid();
    NEW.updated_at := now();
  END IF;
  RETURN NEW;
END
$function$;
