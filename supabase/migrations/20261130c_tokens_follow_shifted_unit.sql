-- ══ Awami Market: tokens follow a shifted unit; SAF-0029 (GF-114) gets its money (20261130c) ══
-- APPLIED 30-Nov-2026 as 20261130072404, on the owner's yes.
-- Owner, 30-Nov-2026: "GF-114 ke SAF-0029 ka masla bhi theek karo". After 20261130a shifted Hafiz Shah Islam's units,
-- NexuFinance still files BRV-0023/29/43 (15,00,000, Tokens #153 #163 #174) under "GF 120" and BRV-0042/45 (10,00,000,
-- #173 #182) under "GF 185". The token ledger (_nf_token_ledger_body: Token Register, Directors' summary, and the
-- SAF money read _saf_money) therefore showed GF-120 as "no received token on an active reservation" and GF-114 /
-- GF-178 with nothing, and SAF-0029 on GF-114 showed 0 received.
-- No voucher is changed. Instead:
--   1. public.unit_token_moves records a unit shift: a token voucher dated on or before moved_on that the ledger finds on
--      from_unit_no is counted on to_unit_no. Later vouchers on the old unit (a new buyer) stay on the old unit.
--      RLS on, no grants: only the SECURITY DEFINER ledger reads it.
--   2. Rows: GF-120 -> GF-114 and GF-185 -> GF-178, moved_on 30-Nov-2026. (GF-121 carried no money.)
--   3. _nf_token_ledger_body: only its first CTE changes, to apply the move to each allocated line's unit key.
--      nf_get_receipt_register reads _nf_token_alloc directly and still shows each voucher's own unit, as booked.
--   4. SAF-0029 (draft) re-reads its money the way saf_submit does: receipts, token numbers, total received, DP balance.
-- The 21100 total, every voucher, price, discount and reservation stay exactly as they are.

CREATE TABLE IF NOT EXISTS public.unit_token_moves (
  id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id   uuid NOT NULL REFERENCES public.companies(id),
  from_unit_no text NOT NULL,
  to_unit_no   text NOT NULL,
  moved_on     date NOT NULL,
  note         text,
  created_at   timestamptz NOT NULL DEFAULT now(),
  UNIQUE (company_id, from_unit_no, moved_on)
);
ALTER TABLE public.unit_token_moves ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.unit_token_moves FROM PUBLIC, anon, authenticated;

INSERT INTO public.unit_token_moves (company_id, from_unit_no, to_unit_no, moved_on, note) VALUES
  ('96d210e7-e63b-4ef0-b1d0-74e622eac7ce', 'GF-120', 'GF-114', '2026-11-30',
   'Hafiz Shah Islam: Tokens #153 #163 #174 (BRV-0023/29/43) shifted with the reservation (20261130a)'),
  ('96d210e7-e63b-4ef0-b1d0-74e622eac7ce', 'GF-185', 'GF-178', '2026-11-30',
   'Hafiz Shah Islam: Tokens #173 #182 (BRV-0042/45) shifted with sale SAL-2026-0025 (20261130a)');

CREATE OR REPLACE FUNCTION public._nf_token_ledger_body(p_company_id uuid, p_from date, p_to date)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
  WITH a AS (   -- 20261130c: a voucher filed under a unit that was later shifted counts on the new unit
    SELECT t.leg_id, t.voucher_id, t.voucher_no, t.system_no, t.voucher_date, t.vsort, t.line_no, t.party_id, t.party,
           t.placeholder,
           COALESCE((SELECT public._nf_unit_no_key(m.to_unit_no) FROM public.unit_token_moves m
                      WHERE m.company_id = p_company_id AND public._nf_unit_no_key(m.from_unit_no) = t.ukey
                        AND t.voucher_date <= m.moved_on
                      ORDER BY m.moved_on DESC LIMIT 1), t.ukey) AS ukey,
           t.amount, t.nos, t.src
      FROM public._nf_token_alloc(p_company_id, p_to) t
     WHERE p_from IS NULL OR t.voucher_date >= p_from
  ),
  ul AS (   -- the company's RMS units, keyed the same way
    SELECT DISTINCT ON (k) k, u.id AS unit_id, u.unit_no,
           COALESCE(NULLIF(u.floor_label, ''), 'Floor ' || COALESCE(u.floor_no::text, '-')) AS floor,
           COALESCE(f.sort_order, u.floor_no, 999) AS fsort
      FROM public.units u
      JOIN public.projects p ON p.id = u.project_id AND p.company_id = p_company_id
      LEFT JOIN public.floors f ON f.id = u.floor_id
      CROSS JOIN LATERAL (SELECT public._nf_unit_no_key(u.unit_no) AS k) kk
     WHERE kk.k IS NOT NULL
     ORDER BY k, u.created_at
  ),
  res AS (  -- the received token on each unit's active reservation (as _token_report_body counts it)
    SELECT ul.k, sum(r.token_amount) AS token
      FROM ul JOIN public.reservations r ON r.unit_id = ul.unit_id
     WHERE r.status = 'active' AND r.token_received AND COALESCE(r.token_amount, 0) > 0
     GROUP BY ul.k
  ),
  pv AS (   -- per unit per voucher, netted (a JV that only renames the buyer nets to 0)
    SELECT ukey, voucher_id, min(voucher_no) AS vno, min(system_no) AS sno, min(voucher_date) AS d, min(vsort) AS vs,
           sum(amount) AS amt,
           string_agg(DISTINCT party, ', ') AS parties, min(src) AS src
      FROM a WHERE ukey IS NOT NULL GROUP BY ukey, voucher_id
  ),
  buyer AS (
    SELECT DISTINCT ON (ukey) ukey, party
      FROM a WHERE ukey IS NOT NULL AND amount > 0 AND NOT placeholder AND party IS NOT NULL
     ORDER BY ukey, vsort DESC, line_no DESC
  ),
  nos AS (
    SELECT ukey, string_agg('#' || nn, ', ' ORDER BY nn) AS nos
      FROM (SELECT DISTINCT ukey, unnest(nos) AS nn FROM a WHERE ukey IS NOT NULL AND amount > 0) z
     GROUP BY ukey
  ),
  per AS (
    SELECT ukey,
           min(d) AS first_date, max(d) AS last_date,
           COALESCE(sum(amt) FILTER (WHERE amt > 0), 0) AS received,
           COALESCE(-sum(amt) FILTER (WHERE amt < 0), 0) AS returned,
           sum(amt) AS net,
           jsonb_agg(jsonb_build_object('date', d, 'voucher_no', vno, 'system_no', sno, 'party', parties, 'amount', amt, 'how', src)
                     ORDER BY vs) FILTER (WHERE amt <> 0) AS lines
      FROM pv GROUP BY ukey
  ),
  rows_ AS (
    SELECT COALESCE(per.ukey, res.k) AS ukey, ul.unit_no, ul.floor, ul.fsort,
           per.first_date, per.last_date,
           COALESCE(per.received, 0) AS received, COALESCE(per.returned, 0) AS returned,
           COALESCE(per.net, 0) AS net,
           COALESCE(res.token, 0) AS res_token,
           buyer.party AS buyer, nos.nos, COALESCE(per.lines, '[]'::jsonb) AS lines
      FROM per
      FULL JOIN res ON res.k = per.ukey
      LEFT JOIN ul ON ul.k = COALESCE(per.ukey, res.k)
      LEFT JOIN buyer ON buyer.ukey = per.ukey
      LEFT JOIN nos ON nos.ukey = per.ukey
  ),
  gl AS (
    SELECT COALESCE(sum(COALESCE(l.credit, 0) - COALESCE(l.debit, 0)) FILTER (WHERE l.account_code = '21100'), 0) AS t21100,
           COALESCE(sum(COALESCE(l.credit, 0) - COALESCE(l.debit, 0)) FILTER (WHERE l.account_code = '21150'), 0) AS t21150
      FROM public.nf_voucher_legs l JOIN public.nf_vouchers v ON v.id = l.voucher_id
     WHERE l.company_id = p_company_id AND l.account_code IN ('21100', '21150') AND v.status = 'POSTED'
       AND (p_from IS NULL OR v.voucher_date >= p_from) AND (p_to IS NULL OR v.voucher_date <= p_to)
  ),
  nounit AS (
    SELECT COALESCE(sum(amount), 0) AS net,
           COALESCE(jsonb_agg(jsonb_build_object('date', voucher_date, 'voucher_no', voucher_no, 'system_no', system_no, 'party', party, 'amount', amount)
                     ORDER BY vsort, line_no), '[]'::jsonb) AS lines
      FROM a WHERE ukey IS NULL
  ),
  unal AS (SELECT public._nf_unallocated_open(p_company_id, p_from, p_to) AS parties)
  SELECT jsonb_build_object(
    'from', p_from, 'to', p_to,
    'compare_reservations', p_from IS NULL,
    'units', COALESCE((SELECT jsonb_agg(jsonb_build_object(
               'unit_code', unit_no, 'floor', floor, 'buyer', buyer, 'tokens', nos,
               'first_date', first_date, 'last_date', last_date,
               'received', received, 'returned', returned, 'net', net,
               'reservation_token', CASE WHEN p_from IS NULL THEN res_token END,
               'difference', CASE WHEN p_from IS NULL THEN net - res_token END,
               'note', CASE
                 WHEN p_from IS NOT NULL OR net = res_token THEN NULL
                 WHEN res_token = 0 AND net <> 0 THEN 'No received token on an active reservation for this unit'
                 WHEN net = 0 THEN 'Reservation shows a received token, the books show none'
                 WHEN abs(net - res_token) <= 10 AND lines::text LIKE '%split equally%'
                   THEN 'Rupee rounding: a receipt shared by several units was split equally here, differently on the reservations'
                 ELSE 'Books and reservation differ' END,
               'lines', lines)
               ORDER BY fsort, COALESCE(NULLIF(substring(unit_no FROM '([0-9]+)'), '')::int, 0), unit_no)
             FROM rows_ WHERE unit_no IS NOT NULL AND (net <> 0 OR res_token <> 0 OR received <> 0)), '[]'::jsonb),
    'not_in_unit_list', COALESCE((SELECT jsonb_agg(jsonb_build_object(
               'unit_code', split_part(ukey, '|', 1) || '-' || split_part(ukey, '|', 2)
                            || CASE WHEN split_part(ukey, '|', 3) <> '' THEN '-' || split_part(ukey, '|', 3) ELSE '' END,
               'buyer', buyer, 'tokens', nos, 'first_date', first_date, 'last_date', last_date,
               'received', received, 'returned', returned, 'net', net, 'lines', lines)
               ORDER BY ukey)
             FROM rows_ WHERE unit_no IS NULL), '[]'::jsonb),
    'no_unit', (SELECT jsonb_build_object('net', net, 'lines', lines) FROM nounit),
    'not_allocated', (SELECT parties FROM unal),
    'totals', jsonb_build_object(
       'units', (SELECT count(*) FROM rows_ WHERE unit_no IS NOT NULL AND net <> 0),
       'units_net', (SELECT COALESCE(sum(net), 0) FROM rows_ WHERE unit_no IS NOT NULL),
       'not_in_unit_list_net', (SELECT COALESCE(sum(net), 0) FROM rows_ WHERE unit_no IS NULL),
       'no_unit_net', (SELECT net FROM nounit),
       'unit_net_total', (SELECT COALESCE(sum(amount), 0) FROM a),
       'not_allocated_total', (SELECT COALESCE(sum((x->>'amount')::numeric), 0) FROM unal, jsonb_array_elements(unal.parties) x),
       'gl_21100', (SELECT t21100 FROM gl),
       'gl_21150', (SELECT t21150 FROM gl),
       'received', (SELECT COALESCE(sum(received), 0) FROM rows_),
       'returned', (SELECT COALESCE(sum(returned), 0) FROM rows_),
       'reservations', CASE WHEN p_from IS NULL THEN (SELECT COALESCE(sum(res_token), 0) FROM rows_) END,
       'units_off', CASE WHEN p_from IS NULL THEN (SELECT count(*) FROM rows_ WHERE unit_no IS NOT NULL AND net <> res_token) END));
$function$;

DO $m$
DECLARE
  v_id uuid := '470d50e2-28d7-496d-ab76-8b37eb2b2d03';   -- SAF-0029
  v_row public.sale_approval_forms; v_blk jsonb; v_m jsonb; v_f jsonb; n int;
BEGIN
  PERFORM public._rms_actor('Rashid Manzoor', 'desk');
  SELECT * INTO v_row FROM public.sale_approval_forms
   WHERE id = v_id AND status = 'draft' AND unit_code = 'GF-114' FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'SAF-0029 is not the GF-114 draft'; END IF;
  v_blk := public._saf_unit_block(v_row.unit_id);
  v_m   := public._saf_money(v_row.company_id, v_blk->>'unit_code');
  IF (v_m->>'total')::numeric <> 1500000 OR v_m->>'token_numbers' <> '#153, #163, #174' THEN
    RAISE EXCEPTION 'GF-114 money is not the shifted 15,00,000: %', v_m; END IF;
  v_f := public._saf_compute(to_jsonb(v_row) || v_blk || jsonb_build_object('total_received', v_m->'total'));
  UPDATE public.sale_approval_forms SET
         token_numbers = v_m->>'token_numbers', receipts = v_m->'receipts', total_received = (v_m->>'total')::numeric,
         dp_balance = (v_f->>'dp_balance')::numeric, money_as_of = now(), updated_at = now()
   WHERE id = v_id;
  GET DIAGNOSTICS n = ROW_COUNT; IF n <> 1 THEN RAISE EXCEPTION 'SAF-0029: % rows', n; END IF;
END $m$;
