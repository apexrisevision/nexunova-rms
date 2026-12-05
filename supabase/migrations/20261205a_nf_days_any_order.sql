-- ══ NexuFinance: days open and close in any order; closing is no longer needed to move on (20261205a) ══
-- Requested by Rashid Manzoor (CFO), 05-Dec-2026: "koi aisa system banao k day close karnay ki zaroorat hee na
-- ho, q k jab tak wo day close nahi hota aagay ya current day pe entry ho hee nahi sakti … ya to ye day close ka
-- concept hee khatam kar dain".
--
-- Until now: one unclosed day per company (index nf_days_one_unclosed), a new day only after the previous one
-- CLOSED and only on a later date, and a closed day could be reopened only when no other day was open.
-- From here:
--   * any number of days may be OPEN at once; a day is opened for any date (today by default) that is after the
--     first day and not in the future, earlier dates included, without closing anything;
--   * "Close day" stays, but only as an optional lock on that one date: a closed date takes no entries until a
--     director reopens it, which now works on any closed day at any time;
--   * journal vouchers: only a date whose own day is CLOSED is locked (was: every date up to the latest closed day);
--   * a back-dated entry may not drive any later date's cash, petty or bank negative (nf_assert_not_negative_from).
-- Not changed: one day per date, the first day's typed opening, voucher legs locked on a CLOSED day, the export
-- lock, director-only reopen with a reason, every audit trigger.

DROP INDEX public.nf_days_one_unclosed;

CREATE OR REPLACE FUNCTION public.nf_days_guard()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_role   text;
  v_latest public.nf_days;
  v_checks jsonb;
  v_hard   jsonb;
  v_mis    jsonb;
  r        record;
BEGIN
  IF TG_OP = 'DELETE' THEN
    IF public.nf_purging(OLD.company_id) THEN RETURN OLD; END IF;
    RAISE EXCEPTION 'NF:DAY_CANNOT_BE_DELETED';
  END IF;
  IF TG_OP = 'UPDATE' AND public.nf_purging(OLD.company_id) THEN RETURN NEW; END IF;

  v_role := public.nf_role(NEW.company_id);

  -- the count total is derived here and nowhere else
  NEW.counted_cash := public.nf_count_total(NEW.denominations);

  -- ── starting a day ────────────────────────────────────────────────────────
  IF TG_OP = 'INSERT' THEN
    IF v_role IS NULL OR v_role = 'viewer' THEN RAISE EXCEPTION 'NF:NOT_ALLOWED'; END IF;
    IF NEW.status <> 'OPEN' OR NEW.submitted_at IS NOT NULL OR NEW.closed_at IS NOT NULL
       OR NEW.close_cash IS NOT NULL OR NEW.variance IS NOT NULL OR NEW.variance_reason IS NOT NULL
       OR NEW.reopen_count <> 0 THEN
      RAISE EXCEPTION 'NF:DAY_MUST_START_OPEN';
    END IF;
    -- one starter at a time per company
    PERFORM pg_advisory_xact_lock(hashtextextended('nf_days:' || NEW.company_id::text, 0));
    SELECT * INTO v_latest FROM public.nf_days
     WHERE company_id = NEW.company_id ORDER BY business_date DESC LIMIT 1;

    IF NEW.is_first_day THEN
      IF v_role <> 'director' THEN RAISE EXCEPTION 'NF:FIRST_DAY_NEEDS_DIRECTOR'; END IF;
      IF v_latest.id IS NOT NULL THEN RAISE EXCEPTION 'NF:FIRST_DAY_EXISTS'; END IF;
    ELSE
      IF v_latest.id IS NULL THEN RAISE EXCEPTION 'NF:NO_FIRST_DAY'; END IF;
      -- Any date may be opened, in any order, while other days are still open (owner, 2026-12-05:
      -- "day close karnay ki zaroorat hee na ho"; 20261205a). Only: after the first day, whose opening
      -- is typed, and not in the future (Pakistan's date). One day per date stays (nf_days_one_per_date).
      IF NEW.business_date <= (SELECT f.business_date FROM public.nf_days f WHERE f.company_id = NEW.company_id AND f.is_first_day) THEN
        RAISE EXCEPTION 'NF:DATE_BEFORE_FIRST_DAY'
          USING DETAIL = (SELECT f.business_date FROM public.nf_days f WHERE f.company_id = NEW.company_id AND f.is_first_day)::text;
      END IF;
      IF NEW.business_date > (now() AT TIME ZONE 'Asia/Karachi')::date THEN
        RAISE EXCEPTION 'NF:DATE_FUTURE' USING DETAIL = NEW.business_date::text;
      END IF;
    END IF;
    NEW.created_by := auth.uid();
    NEW.created_at := now();
    NEW.version    := 0;
    RETURN NEW;
  END IF;

  -- ── UPDATE ────────────────────────────────────────────────────────────────
  IF v_role IS NULL OR v_role = 'viewer' THEN RAISE EXCEPTION 'NF:NOT_ALLOWED'; END IF;

  IF NEW.id <> OLD.id OR NEW.company_id <> OLD.company_id OR NEW.business_date <> OLD.business_date
     OR NEW.is_first_day <> OLD.is_first_day OR NEW.closing_no <> OLD.closing_no
     OR NEW.created_by <> OLD.created_by OR NEW.created_at <> OLD.created_at THEN
    RAISE EXCEPTION 'NF:IMMUTABLE_COLUMN';
  END IF;

  IF NEW.status = OLD.status THEN
    -- R7: nothing about a submitted or closed day changes except by a transition
    IF OLD.status <> 'OPEN' THEN RAISE EXCEPTION 'NF:DAY_LOCKED'; END IF;
    IF (NEW.submitted_by, NEW.submitted_at, NEW.closed_by, NEW.closed_at, NEW.close_cash, NEW.close_petty,
        NEW.close_bank, NEW.variance, NEW.variance_reason, NEW.last_return_reason, NEW.last_reopen_reason,
        NEW.reopen_count)
       IS DISTINCT FROM
       (OLD.submitted_by, OLD.submitted_at, OLD.closed_by, OLD.closed_at, OLD.close_cash, OLD.close_petty,
        OLD.close_bank, OLD.variance, OLD.variance_reason, OLD.last_return_reason, OLD.last_reopen_reason,
        OLD.reopen_count) THEN
      RAISE EXCEPTION 'NF:IMMUTABLE_COLUMN';
    END IF;
    IF (NEW.typed_open_cash, NEW.typed_open_petty, NEW.typed_open_bank)
       IS DISTINCT FROM (OLD.typed_open_cash, OLD.typed_open_petty, OLD.typed_open_bank)
       AND v_role <> 'director' THEN
      RAISE EXCEPTION 'NF:OPENING_NEEDS_DIRECTOR';
    END IF;
  ELSE
    -- a transition changes the state and nothing the checks read
    IF (NEW.typed_open_cash, NEW.typed_open_petty, NEW.typed_open_bank, NEW.denominations, NEW.remarks)
       IS DISTINCT FROM
       (OLD.typed_open_cash, OLD.typed_open_petty, OLD.typed_open_bank, OLD.denominations, OLD.remarks) THEN
      RAISE EXCEPTION 'NF:TRANSITION_CHANGES_DATA';
    END IF;

    IF NEW.status IN ('SUBMITTED','CLOSED') AND OLD.status IN ('OPEN','SUBMITTED') AND NEW.status <> OLD.status THEN
      -- R6
      v_checks := public.nf_checks(NEW.id);
      SELECT COALESCE(jsonb_agg(c), '[]'::jsonb) INTO v_hard FROM jsonb_array_elements(v_checks) c
       WHERE c->>'key' <> 'count_mismatch';
      SELECT c INTO v_mis FROM jsonb_array_elements(v_checks) c WHERE c->>'key' = 'count_mismatch';
      IF jsonb_array_length(v_hard) > 0 THEN
        RAISE EXCEPTION 'NF:CHECKS_FAILED' USING DETAIL = v_hard::text;
      END IF;

      IF NEW.status = 'SUBMITTED' THEN
        -- An accountant may hand a short or over day to the director; nothing else.
        IF NEW.variance_reason IS NOT NULL THEN RAISE EXCEPTION 'NF:TRANSITION_CHANGES_DATA'; END IF;
        NEW.submitted_by := auth.uid();
        NEW.submitted_at := now();
        NEW.last_return_reason := NULL;
      ELSE
        IF v_mis IS NOT NULL THEN
          IF v_role <> 'director' THEN
            RAISE EXCEPTION 'NF:VARIANCE_NEEDS_DIRECTOR' USING DETAIL = v_mis::text;
          END IF;
          IF NEW.variance_reason IS NULL OR btrim(NEW.variance_reason) = '' THEN
            RAISE EXCEPTION 'NF:VARIANCE_REASON_REQUIRED' USING DETAIL = v_mis::text;
          END IF;
        ELSIF NEW.variance_reason IS NOT NULL THEN
          RAISE EXCEPTION 'NF:NO_VARIANCE_TO_EXPLAIN';
        END IF;
        SELECT * INTO r FROM public.nf_position_row(NEW.id);
        NEW.close_cash  := r.close_cash;
        NEW.close_petty := r.close_petty;
        NEW.close_bank  := r.close_bank;
        NEW.variance    := r.close_cash - NEW.counted_cash;
        NEW.closed_by   := auth.uid();
        NEW.closed_at   := now();
        IF NEW.submitted_at IS NULL THEN
          NEW.submitted_by := auth.uid();
          NEW.submitted_at := NEW.closed_at;
        END IF;
        NEW.last_reopen_reason := NULL;   -- so the next reopen must bring its own
      END IF;

    ELSIF OLD.status = 'SUBMITTED' AND NEW.status = 'OPEN' THEN
      IF v_role <> 'director' THEN RAISE EXCEPTION 'NF:RETURN_NEEDS_DIRECTOR'; END IF;
      IF NEW.last_return_reason IS NULL OR btrim(NEW.last_return_reason) = '' THEN
        RAISE EXCEPTION 'NF:REASON_REQUIRED';
      END IF;
      NEW.submitted_by := NULL;
      NEW.submitted_at := NULL;

    ELSIF OLD.status = 'CLOSED' AND NEW.status = 'OPEN' THEN
      -- R7
      IF v_role <> 'director' THEN RAISE EXCEPTION 'NF:REOPEN_NEEDS_DIRECTOR'; END IF;
      IF NEW.last_reopen_reason IS NULL OR btrim(NEW.last_reopen_reason) = '' THEN
        RAISE EXCEPTION 'NF:REASON_REQUIRED';
      END IF;
      -- NF:LATER_DAY_EXISTS removed here (owner decision, 2026-09-18):
      -- it existed only because the chained opening (fixed in 20260918b)
      -- could not see an earlier edit. In its place: a day may be
      -- reopened at any point *within its still-open accounting period*;
      -- once a period is locked or exported to QuickBooks, no day inside
      -- it may be reopened at all — corrections from that point on are a
      -- new voucher dated in the current open period, never a rewrite of
      -- history.
      --
      -- STATUS, corrected 2026-09-20 (AUDIT_REPORT.md LOW-1). The comment
      -- above used to end "period locking does not exist yet". Half of it
      -- does now, and the half that does is the half that mattered:
      -- 20260919k locks an EXPORTED VOUCHER. nf_save_line and
      -- nf_delete_line both refuse to touch a voucher already written to an
      -- IIF batch (NF:VOUCHER_ALREADY_EXPORTED), and 20260919p added
      -- NF:PERIOD_CLOSED to nf_jv_save / nf_jv_delete for any date on or
      -- before the latest CLOSED day. So reopening a day can no longer be
      -- used to EDIT a voucher QuickBooks already has.
      --
      -- What is still missing is the DAY-level gate: reopening such a day
      -- is itself still permitted, and once open a NEW line may be added to
      -- it, landing inside a period QuickBooks has already been given. That
      -- is still future work, so the rule enforced here today is still
      -- "any day" — and still not the final word.
      NEW.close_cash := NULL; NEW.close_petty := NULL; NEW.close_bank := NULL;
      NEW.variance := NULL; NEW.variance_reason := NULL;
      NEW.closed_by := NULL; NEW.closed_at := NULL;
      NEW.submitted_by := NULL; NEW.submitted_at := NULL;
      NEW.reopen_count := OLD.reopen_count + 1;

    ELSE
      RAISE EXCEPTION 'NF:BAD_TRANSITION' USING DETAIL = OLD.status || ' -> ' || NEW.status;
    END IF;
  END IF;

  NEW.version    := OLD.version + 1;
  NEW.updated_by := auth.uid();
  NEW.updated_at := now();
  RETURN NEW;
END
$function$;

CREATE OR REPLACE FUNCTION public.nf_start_next_day(p_company_id uuid, p_date date)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_first public.nf_days;
  v_last_no text;
  v_m text[];
  v_no text;
  v_date date;
  v_id uuid;
BEGIN
  PERFORM public.nf_require_role(p_company_id, ARRAY['accountant','director']);
  SELECT * INTO v_first FROM public.nf_days WHERE company_id = p_company_id AND is_first_day;
  IF v_first.id IS NULL THEN RAISE EXCEPTION 'NF:NO_FIRST_DAY'; END IF;

  -- 20261205a: no "close the previous day first". The date asked for (today in Pakistan when none
  -- is given) is opened; if it is already there, open or closed, that day is simply returned.
  v_date := COALESCE(p_date, (now() AT TIME ZONE 'Asia/Karachi')::date);
  SELECT id INTO v_id FROM public.nf_days WHERE company_id = p_company_id AND business_date = v_date;
  IF v_id IS NOT NULL THEN RETURN public.nf_day_json(v_id); END IF;

  -- The closing number is the highest one so far plus one, keeping its zero padding (DC-015 → DC-016),
  -- in the order days are opened, which need not be date order any more.
  PERFORM pg_advisory_xact_lock(hashtextextended('nf_days:' || p_company_id::text, 0));
  SELECT closing_no INTO v_last_no FROM public.nf_days
   WHERE company_id = p_company_id AND closing_no ~ '[0-9]+$'
   ORDER BY (substring(closing_no from '([0-9]+)$'))::numeric DESC LIMIT 1;
  v_m := regexp_match(COALESCE(v_last_no, v_first.closing_no), '^(.*?)([0-9]+)$');
  IF v_m IS NULL THEN RAISE EXCEPTION 'NF:CLOSING_NO_NOT_NUMBERED' USING DETAIL = v_first.closing_no; END IF;
  v_no := v_m[1] || lpad((v_m[2]::numeric + 1)::text, length(v_m[2]), '0');

  BEGIN
    INSERT INTO public.nf_days (company_id, business_date, closing_no, status, is_first_day, created_by)
    VALUES (p_company_id, v_date, v_no, 'OPEN', false, auth.uid())
    RETURNING id INTO v_id;
  EXCEPTION WHEN unique_violation THEN
    DECLARE c text; BEGIN
      GET STACKED DIAGNOSTICS c = CONSTRAINT_NAME;
      RAISE EXCEPTION '%', public.nf_translate(c, SQLSTATE, SQLERRM);
    END;
  END;
  RETURN public.nf_day_json(v_id);
END
$function$;

CREATE OR REPLACE FUNCTION public.nf_assert_not_negative_from(p_company_id uuid, p_from date)
 RETURNS void
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
-- 20261205a. Days can now be opened and edited in any order, so a payment entered on an earlier date
-- can leave a later date short even though its own day is fine. Checks the closing cash, petty and bank
-- of every date from p_from on (the running position, all posted vouchers, the first day's typed opening).
DECLARE
  r record;
BEGIN
  SELECT x.d, x.cash, x.petty, x.bank INTO r FROM (
    SELECT m.d,
           g.typed_open_cash  + sum(m.c) OVER w AS cash,
           g.typed_open_petty + sum(m.p) OVER w AS petty,
           g.typed_open_bank  + sum(m.b) OVER w AS bank
      FROM public.nf_days g
      JOIN (SELECT v.voucher_date AS d,
                   COALESCE(sum(l.debit - l.credit) FILTER (WHERE a.via = 'Cash'),  0) AS c,
                   COALESCE(sum(l.debit - l.credit) FILTER (WHERE a.via = 'Petty'), 0) AS p,
                   COALESCE(sum(l.debit - l.credit) FILTER (WHERE a.via = 'Bank'),  0) AS b
              FROM public.nf_voucher_legs l
              JOIN public.nf_vouchers v ON v.id = l.voucher_id
              JOIN public.nf_accounts a ON a.company_id = l.company_id AND a.code = l.account_code
             WHERE l.company_id = p_company_id AND v.status = 'POSTED' AND a.via IS NOT NULL
             GROUP BY v.voucher_date) m ON m.d >= g.business_date
     WHERE g.company_id = p_company_id AND g.is_first_day
    WINDOW w AS (ORDER BY m.d)) x
   WHERE x.d >= p_from AND (x.cash < 0 OR x.petty < 0 OR x.bank < 0)
   ORDER BY x.d LIMIT 1;
  IF FOUND THEN
    RAISE EXCEPTION 'NF:NEGATIVE_POSITION'
      USING DETAIL = json_build_object('via', CASE WHEN r.cash < 0 THEN 'Cash' WHEN r.petty < 0 THEN 'Petty' ELSE 'Bank' END,
                                       'would_be', CASE WHEN r.cash < 0 THEN r.cash WHEN r.petty < 0 THEN r.petty ELSE r.bank END,
                                       'on', r.d)::text,
            HINT   = 'A payment cannot exceed the money available, on this date or any later one.';
  END IF;
END
$function$;

REVOKE EXECUTE ON FUNCTION public.nf_assert_not_negative_from(uuid, date) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.nf_assert_not_negative(p_day_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  r record;
  v_via text; v_amt numeric;
BEGIN
  SELECT * INTO r FROM public.nf_position_row(p_day_id);
  IF    r.close_cash  < 0 THEN v_via := 'Cash';  v_amt := r.close_cash;
  ELSIF r.close_petty < 0 THEN v_via := 'Petty'; v_amt := r.close_petty;
  ELSIF r.close_bank  < 0 THEN v_via := 'Bank';  v_amt := r.close_bank;
  END IF;
  IF v_via IS NOT NULL THEN
    RAISE EXCEPTION 'NF:NEGATIVE_POSITION'
      USING DETAIL = json_build_object('via', v_via, 'would_be', v_amt)::text,
            HINT   = 'A payment cannot exceed the money available.';
  END IF;
  -- and no later date either: days are entered in any order now (20261205a)
  PERFORM public.nf_assert_not_negative_from(
    (SELECT d.company_id FROM public.nf_days d WHERE d.id = p_day_id),
    (SELECT d.business_date + 1 FROM public.nf_days d WHERE d.id = p_day_id));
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
  -- rejected voucher must not have a side effect.
  -- 20261205a: only a date whose own day is CLOSED is locked; other dates stay open (days close in any order now).
  IF p_voucher_date IS NOT NULL THEN
    -- Pakistan's date, not the server's UTC one: between 00:00 and 05:00 PKT the
    -- two differ, and "today" on the screen was refused as a future date
    -- (docs/findings/2026-09-22-Q-jv-future-date-uses-utc.md).
    IF p_voucher_date > (now() AT TIME ZONE 'Asia/Karachi')::date THEN
      RAISE EXCEPTION 'NF:DATE_FUTURE' USING DETAIL = p_voucher_date::text;
    END IF;
    SELECT business_date INTO v_latest_closed
      FROM public.nf_days WHERE company_id = p_company_id AND status = 'CLOSED' AND business_date = p_voucher_date;
    IF v_latest_closed IS NOT NULL THEN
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

CREATE OR REPLACE FUNCTION public.nf_jv_delete(p_voucher_id uuid, p_version integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_voucher public.nf_vouchers;
  v_exported_at timestamptz;
  v_latest_closed date;
BEGIN
  SELECT * INTO v_voucher FROM public.nf_vouchers v
   WHERE v.id = p_voucher_id
     AND EXISTS (SELECT 1 FROM public.nf_members m
                  WHERE m.company_id = v.company_id AND m.user_id = auth.uid() AND m.active)
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'NF:VOUCHER_NOT_FOUND'; END IF;
  PERFORM public.nf_require_role(v_voucher.company_id, ARRAY['accountant','director']);
  PERFORM public.nf_assert_own_voucher(v_voucher.id);  -- only its own entrant (20261118i)
  -- a daily-closing line is not this function's business; it has its own path
  -- with its own day-locked guard
  IF v_voucher.day_id IS NOT NULL THEN RAISE EXCEPTION 'NF:NOT_A_JOURNAL_VOUCHER'; END IF;

  -- A database-level fact, not a UI omission (docs/AUDIT_REPORT.md
  -- CRITICAL-3): an imported historical voucher is never deletable through
  -- this path, whether or not nf_jv_list would have offered it.
  IF v_voucher.source <> 'JV' THEN
    RAISE EXCEPTION 'NF:IMPORTED_LOCKED' USING DETAIL = v_voucher.voucher_no;
  END IF;

  SELECT b.exported_at INTO v_exported_at FROM public.nf_iif_batch_vouchers b
   WHERE b.voucher_id = v_voucher.id ORDER BY b.exported_at DESC LIMIT 1;
  IF v_exported_at IS NOT NULL THEN
    RAISE EXCEPTION 'NF:VOUCHER_ALREADY_EXPORTED'
      USING DETAIL = json_build_object('voucher', v_voucher.voucher_no, 'exported_at', v_exported_at)::text;
  END IF;

  -- 20261205a: only a date whose own day is CLOSED is locked; other dates stay open (days close in any order now).
  SELECT business_date INTO v_latest_closed
    FROM public.nf_days WHERE company_id = v_voucher.company_id AND status = 'CLOSED' AND business_date = v_voucher.voucher_date;
  IF v_latest_closed IS NOT NULL THEN
    RAISE EXCEPTION 'NF:PERIOD_CLOSED' USING DETAIL = json_build_object('voucher_date', v_voucher.voucher_date, 'latest_closed', v_latest_closed)::text;
  END IF;

  PERFORM public.nf_check_version(p_version, v_voucher.version);

  DELETE FROM public.nf_voucher_legs WHERE voucher_id = v_voucher.id;
  DELETE FROM public.nf_vouchers WHERE id = v_voucher.id;
  RETURN jsonb_build_object('deleted', v_voucher.voucher_no);
END
$function$;

CREATE OR REPLACE FUNCTION public.nf_set_manual_no(p_voucher_id uuid, p_manual_no text, p_version integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v public.nf_vouchers;
  v_type text;
  v_manual text := upper(btrim(COALESCE(p_manual_no, '')));
  v_status text;
  v_latest_closed date;
  v_used public.nf_vouchers;
BEGIN
  SELECT * INTO v FROM public.nf_vouchers x
   WHERE x.id = p_voucher_id
     AND EXISTS (SELECT 1 FROM public.nf_members m WHERE m.company_id = x.company_id AND m.user_id = auth.uid() AND m.active)
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'NF:VOUCHER_NOT_FOUND'; END IF;
  PERFORM public.nf_require_role(v.company_id, ARRAY['accountant','director']);
  PERFORM public.nf_assert_own_voucher(v.id);  -- only its own entrant (20261118i)

  v_type := upper(split_part(v.voucher_no, '-', 1));
  IF v.source = 'IMPORT' OR v_type NOT IN ('CRV','BRV','CPV','BPV','JV') THEN
    RAISE EXCEPTION 'NF:IMPORTED_LOCKED' USING DETAIL = v.voucher_no;
  END IF;
  IF v_manual = '' OR v_manual ~ '^(CRV|BRV|CPV|BPV|JV)-?$' THEN v_manual := NULL; END IF;
  IF v_type = 'JV' AND v_manual ~ '^(CRV|BRV|CPV|BPV)-' THEN
    RAISE EXCEPTION 'NF:VOUCHER_PREFIX_IS_CASHBOOK' USING DETAIL = v_manual;
  END IF;

  IF EXISTS (SELECT 1 FROM public.nf_iif_batch_vouchers b WHERE b.voucher_id = v.id) THEN
    RAISE EXCEPTION 'NF:VOUCHER_ALREADY_EXPORTED' USING DETAIL = json_build_object('voucher', v.voucher_no)::text;
  END IF;
  IF v.day_id IS NOT NULL THEN
    SELECT status INTO v_status FROM public.nf_days WHERE id = v.day_id;
    IF v_status <> 'OPEN' THEN RAISE EXCEPTION 'NF:DAY_LOCKED' USING DETAIL = v_status; END IF;
  ELSE
    -- 20261205a: only a date whose own day is CLOSED is locked; other dates stay open (days close in any order now).
    SELECT business_date INTO v_latest_closed FROM public.nf_days WHERE company_id = v.company_id AND status = 'CLOSED' AND business_date = v.voucher_date;
    IF v_latest_closed IS NOT NULL THEN
      RAISE EXCEPTION 'NF:PERIOD_CLOSED' USING DETAIL = json_build_object('voucher_date', v.voucher_date, 'latest_closed', v_latest_closed)::text;
    END IF;
  END IF;
  PERFORM public.nf_check_version(p_version, v.version);

  IF v_manual IS NOT NULL THEN
    SELECT * INTO v_used FROM public.nf_vouchers x
     WHERE x.company_id = v.company_id AND x.manual_no = v_manual
       AND upper(split_part(x.voucher_no, '-', 1)) = v_type AND x.id <> v.id
     LIMIT 1;
    IF FOUND THEN
      RAISE EXCEPTION 'NF:DUPLICATE_VOUCHER'
        USING DETAIL = (CASE WHEN public.nf_member_cash_box(v.company_id) = 'Petty' AND v_used.created_by IS DISTINCT FROM auth.uid() THEN json_build_object('voucher', v_manual, 'by', 'Head Office', 'hidden', true)::text ELSE json_build_object('voucher', v_manual, 'used_on', v_used.voucher_date, 'system_no', v_used.voucher_no)::text END);
    END IF;
  END IF;

  BEGIN
    UPDATE public.nf_vouchers
       SET manual_no = v_manual, version = version + 1, updated_by = auth.uid(), updated_at = now()
     WHERE id = v.id
    RETURNING * INTO v;
  EXCEPTION WHEN unique_violation THEN
    RAISE EXCEPTION 'NF:DUPLICATE_VOUCHER' USING DETAIL = json_build_object('voucher', v_manual)::text;
  END;
  RETURN jsonb_build_object('id', v.id, 'voucher_no', v.voucher_no, 'manual_no', v.manual_no, 'version', v.version);
END
$function$;
