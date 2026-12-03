-- ══ NexuFinance: a ledger-only login for the site accountant (20261203a) ══
-- APPLIED 03-Dec-2026 as 20261203103424, on Rashid's yes.
-- Requested by Rashid Manzoor (CFO), 03-Dec-2026: Sharose (site accountant) should check party ledgers, clients and
-- parties, to see what has been paid to whom and what is still to be received, and nothing else: no closing sheet,
-- no P&L / Balance Sheet / Trial Balance / General Ledger / other reports.
--
-- A fourth NF role, 'ledger'. Every NF function gates with nf_require_role(company, ARRAY[...]); none of the existing
-- arrays lists 'ledger', so every write and every other report refuses it (NF:NOT_ALLOWED) without being touched.
-- Only three functions take it:
--   nf_list_all_parties      the party picker (unchanged otherwise)
--   nf_get_party_statement   one party's ledger, all accounts, running balance (unchanged otherwise)
--   nf_get_party_balances    NEW: every party's total debit, total credit and balance, for the list screen
-- nf_is_member (behind the SELECT policies on the nf_ tables) refuses 'ledger' the same way it refuses 'site', so a
-- ledger login cannot read vouchers, days or accounts straight from the tables either.
-- Sharose's membership (inactive since 23-Nov) becomes role 'ledger', active, through nf_set_member as Rashid.
-- No voucher, balance, guard or audit trigger is changed.

ALTER TABLE public.nf_members DROP CONSTRAINT nf_members_role_check;
ALTER TABLE public.nf_members ADD CONSTRAINT nf_members_role_check
  CHECK (role = ANY (ARRAY['accountant'::text, 'director'::text, 'viewer'::text, 'ledger'::text]));

CREATE OR REPLACE FUNCTION public.nf_is_member(p_company_id uuid, p_director_only boolean)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
  SELECT EXISTS (
    SELECT 1 FROM public.nf_members m
     WHERE m.company_id = p_company_id
       AND m.user_id = auth.uid()
       AND m.active
       -- a site accountant reads his own site days through the site functions
       -- only; he never reads the HO books, the bank or the reports (20261117b).
       -- A ledger login reads party ledgers through their two functions only,
       -- never the tables (20261203a).
       AND m.role NOT IN ('site', 'ledger')
       AND (NOT p_director_only OR m.role = 'director'));
$function$;

CREATE OR REPLACE FUNCTION public.nf_list_all_parties(p_company_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE v_out jsonb;
BEGIN
  PERFORM public.nf_require_role(p_company_id, ARRAY['accountant','director','viewer','ledger']);
  SELECT COALESCE(jsonb_agg(jsonb_build_object(
           'id', p.id, 'name', p.name, 'kind', p.kind,
           'aliases', COALESCE((SELECT jsonb_agg(pa.alias ORDER BY pa.alias)
                                   FROM public.nf_party_aliases pa
                                  WHERE pa.company_id = p_company_id AND pa.party_id = p.id), '[]'::jsonb))
           ORDER BY p.name), '[]'::jsonb)
    INTO v_out
    FROM public.nf_parties p
   WHERE p.company_id = p_company_id AND p.is_active;
  RETURN v_out;
END
$function$;

CREATE OR REPLACE FUNCTION public.nf_get_party_statement(p_company_id uuid, p_party_id uuid, p_from date, p_to date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_party public.nf_parties;
  v_opening numeric;
  v_out jsonb;
BEGIN
  PERFORM public.nf_require_role(p_company_id, ARRAY['accountant','director','viewer','ledger']);
  PERFORM public.nf_assert_head_office(p_company_id);  -- not the site cash box login (20261118i)
  SELECT * INTO v_party FROM public.nf_parties WHERE company_id = p_company_id AND id = p_party_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'NF:PARTY_NOT_FOUND' USING DETAIL = p_party_id::text; END IF;

  v_opening := CASE WHEN p_from IS NULL THEN 0 ELSE (
    SELECT COALESCE(sum(l.debit - l.credit), 0)
      FROM public.nf_voucher_legs l
      JOIN public.nf_vouchers v ON v.id = l.voucher_id
     WHERE l.company_id = p_company_id AND l.party_id = p_party_id
       AND v.status = 'POSTED' AND v.voucher_date < p_from) END;

  WITH entries AS (
    SELECT v.voucher_date, v.voucher_no, v.narration, l.memo, l.account_code, a.name AS account_name,
           l.floor_code, f.qb_class AS floor_name, l.debit, l.credit, l.line_no,
           v_opening + sum(l.debit - l.credit) OVER (ORDER BY v.voucher_date, v.sort, v.created_at, l.line_no
                                                       ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS running_balance
      FROM public.nf_voucher_legs l
      JOIN public.nf_vouchers v ON v.id = l.voucher_id
      JOIN public.nf_accounts a ON a.company_id = l.company_id AND a.code = l.account_code
      JOIN public.nf_floors f ON f.company_id = l.company_id AND f.code = l.floor_code
     WHERE l.company_id = p_company_id AND l.party_id = p_party_id AND v.status = 'POSTED'
       AND (p_from IS NULL OR v.voucher_date >= p_from) AND (p_to IS NULL OR v.voucher_date <= p_to)
     ORDER BY v.voucher_date, v.sort, v.created_at, l.line_no
  )
  SELECT jsonb_build_object(
    'party', jsonb_build_object('id', v_party.id, 'name', v_party.name, 'kind', v_party.kind),
    'from', p_from, 'to', p_to,
    'opening', v_opening,
    'closing', v_opening + COALESCE((SELECT sum(debit - credit) FROM entries), 0),
    'entries', COALESCE((SELECT jsonb_agg(jsonb_build_object(
                 'voucher_date', voucher_date, 'voucher_no', voucher_no, 'narration', narration, 'memo', memo,
                 'account_code', account_code, 'account_name', account_name,
                 'floor_code', floor_code, 'floor_name', floor_name,
                 'debit', debit, 'credit', credit, 'running_balance', running_balance) ORDER BY voucher_date, line_no)
               FROM entries), '[]'::jsonb))
    INTO v_out;
  RETURN v_out;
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
  -- every active party, with what is posted against it on any account up to p_as_of (NULL = all time);
  -- balance = debit - credit: positive = the party owes us, negative = we owe the party / hold its advance
  SELECT COALESCE(jsonb_agg(jsonb_build_object(
           'id', p.id, 'name', p.name, 'kind', p.kind,
           'debit', COALESCE(t.dr, 0), 'credit', COALESCE(t.cr, 0), 'balance', COALESCE(t.dr, 0) - COALESCE(t.cr, 0),
           'entries', COALESCE(t.n, 0), 'last_date', t.last_date)
           ORDER BY p.name), '[]'::jsonb)
    INTO v_out
    FROM public.nf_parties p
    LEFT JOIN (SELECT l.party_id, sum(l.debit) AS dr, sum(l.credit) AS cr, count(*) AS n, max(v.voucher_date) AS last_date
                 FROM public.nf_voucher_legs l
                 JOIN public.nf_vouchers v ON v.id = l.voucher_id
                WHERE l.company_id = p_company_id AND v.status = 'POSTED'
                  AND (p_as_of IS NULL OR v.voucher_date <= p_as_of)
                GROUP BY l.party_id) t ON t.party_id = p.id
   WHERE p.company_id = p_company_id AND p.is_active;
  RETURN v_out;
END
$function$;

REVOKE ALL ON FUNCTION public.nf_get_party_balances(uuid, date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.nf_get_party_balances(uuid, date) TO authenticated;

-- Sharose: ledger only (nf_set_member as Rashid, for this transaction only, so the director check and nf_members_guard run as usual)
DO $m$
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', '315f2852-852f-4653-9253-a5a27a7828c8', 'role', 'authenticated')::text, true);
  IF NOT EXISTS (SELECT 1 FROM public.nf_members WHERE company_id = '96d210e7-e63b-4ef0-b1d0-74e622eac7ce'
                    AND user_id = '671bc3d9-f794-4e75-ab18-8fab2feb1466' AND display_name = 'Sharose') THEN
    RAISE EXCEPTION 'Sharose is not the NF member expected'; END IF;
  PERFORM public.nf_set_member('96d210e7-e63b-4ef0-b1d0-74e622eac7ce', '671bc3d9-f794-4e75-ab18-8fab2feb1466', 'ledger', 'Sharose', true);
  PERFORM set_config('request.jwt.claims', '', true);
END $m$;
