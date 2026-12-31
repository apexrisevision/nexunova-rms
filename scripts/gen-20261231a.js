#!/usr/bin/env node
/* Builds supabase/migrations/20261231a_saf_receipt_number.sql from the LIVE definitions of
   _saf_money and _saf_make_sale (read only). Each edit must match exactly once. */
const fs = require('fs'), path = require('path');
const { q } = require('./_sbq');
const once = (s, a, b) => { if (s.split(a).length !== 2) throw new Error('not exactly once: ' + a); return s.replace(a, () => b); };
(async () => {
  const rows = await q(`select proname, pg_get_functiondef(oid) def from pg_proc
     where pronamespace = 'public'::regnamespace and proname in ('_saf_money','_saf_make_sale')`);
  const def = n => { const r = rows.filter(x => x.proname === n); if (r.length !== 1) throw new Error(n); return r[0].def.replace(/\r/g, '').trimEnd(); };
  const money = once(def('_saf_money'),
    `                'system_no',  l->>'system_no',\n`,
    `                'system_no',  l->>'system_no',
                -- 20261231a: the receipt-book (token) number, for payments.manual_number
                'token_no',   (SELECT public._nf_receipt_no(v.manual_no, v.narration) FROM public.nf_vouchers v
                                WHERE v.company_id = p_company AND v.voucher_no = l->>'system_no' LIMIT 1),\n`);
  const sale = once(def('_saf_make_sale'),
    `      p_by::text, NULL, NULL, NULL);`,
    `      p_by::text, NULL, NULL, NULLIF(r->>'token_no', ''));  -- 20261231a: the receipt (token) number`);
  const sql = `-- 20261231a: payments made from an approved SAF carry the receipt (token) number
-- (Rashid, 31-Dec-2026).
--
-- _saf_make_sale recorded every "received before the sale" payment with no
-- manual_number, so a search by R# in Receipts found nothing.
--
-- a. _nf_receipt_no: the one rule. manual_no when it is a receipt-book number
--    ("281", "365-B"); else the first "Token #n" / "Receipt #n" in the narration (older
--    vouchers have manual_no "CRV-0045" and "Token #179" in words); else NULL. A bare #n is
--    not taken: JV-0095 (the LG-10 corridor shift) names other buyers' tokens, and LG-11
--    would have been given #303.
-- b. _saf_money puts it on every receipt as token_no.
-- c. _saf_make_sale passes it as p_manual_number.
-- d. Back-fill: only manual_number, only where it is NULL. A payment whose voucher
--    has no number (QuickBooks history, "token # to be given") stays empty.
--    Three are set by name: PAY-2612-0007 (LG-13) = 330, from its own note; PAY-2611-0033
--    and PAY-2611-0035 (FF-108, FF-184) = 138/140, as JV-0066 covers both tokens.
-- e. Every plain draft is refreshed once, so its receipts show token_no.
-- Amounts, dates, statuses and the schedule are not touched.
-- b and c are the live definitions of 31-Dec-2026 with only the marked lines changed.

CREATE OR REPLACE FUNCTION public._nf_receipt_no(p_manual_no text, p_narration text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'public'
AS $function$
  SELECT CASE WHEN p_manual_no ~ '^\\d+(-[A-Z0-9]+)?$' THEN p_manual_no
              ELSE substring(p_narration FROM '(?:[Tt]oken|[Rr]eceipt) #(\\d+)') END
$function$;
REVOKE ALL ON FUNCTION public._nf_receipt_no(text, text) FROM PUBLIC, anon, authenticated;

${money};

${sale};

-- d. back-fill
DO $backfill$
DECLARE v_n int; v_named int;
BEGIN
  UPDATE public.payments p SET manual_number = x.no
    FROM (VALUES ('PAY-2612-0007', '330', 'NexuFinance CRV-0066 %Token #330 %'),
                 ('PAY-2611-0033', '138/140', 'NexuFinance JV-000003, received before the sale%'),
                 ('PAY-2611-0035', '138/140', 'NexuFinance JV-000003, received before the sale%')) AS x(code, no, note)
   WHERE p.company_id = '96d210e7-e63b-4ef0-b1d0-74e622eac7ce' AND p.payment_code = x.code
     AND p.manual_number IS NULL AND p.notes LIKE x.note;
  GET DIAGNOSTICS v_named = ROW_COUNT;
  IF v_named <> 3 THEN RAISE EXCEPTION '20261231a: expected 3 named payments, found %', v_named; END IF;

  UPDATE public.payments p SET manual_number = public._nf_receipt_no(v.manual_no, v.narration)
    FROM public.nf_vouchers v
   WHERE p.manual_number IS NULL
     AND p.notes ~ '^NexuFinance \\S+, received before the sale \\(SAF-\\d+\\)$'
     AND v.company_id = p.company_id
     AND v.voucher_no = substring(p.notes FROM '^NexuFinance (\\S+), received before the sale')
     AND public._nf_receipt_no(v.manual_no, v.narration) IS NOT NULL;
  GET DIAGNOSTICS v_n = ROW_COUNT;
  RAISE NOTICE '20261231a: % payments given their receipt number', v_n + v_named;
END $backfill$;

-- e. refresh every plain draft once (trigger saf_draft_money does the work, as in 20261224g)
UPDATE public.sale_approval_forms SET updated_at = updated_at
 WHERE status = 'draft' AND transfers_sale_id IS NULL AND modifies_sale_id IS NULL;
`;
  fs.writeFileSync(path.join(__dirname, '..', 'supabase', 'migrations', '20261231a_saf_receipt_number.sql'), sql);
  console.log('written', sql.length);
})().catch(e => { console.error(e); process.exit(1); });
