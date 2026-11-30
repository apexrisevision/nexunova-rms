#!/usr/bin/env node
/* Dry run of 20261130c. The migration has DDL, so it runs inside BEGIN and a closing DO block raises the after-state:
   the error aborts the transaction and nothing stays. The before-state is read first, on its own. */
const fs = require('fs'), path = require('path');
const { REF, TOKEN } = require('./_sbq');
const body = fs.readFileSync(path.join(__dirname, '..', 'supabase', 'migrations', '20261130c_tokens_follow_shifted_unit.sql'), 'utf8');
const co = '96d210e7-e63b-4ef0-b1d0-74e622eac7ce';
const state = `(WITH L AS (SELECT public._nf_token_ledger_body('${co}', NULL, NULL) j)
  SELECT jsonb_build_object(
  'ledger', (SELECT jsonb_object_agg(e->>'unit_code', jsonb_build_object('net', e->'net', 'res', e->'reservation_token', 'diff', e->'difference', 'tokens', e->'tokens', 'note', e->'note'))
     FROM L, jsonb_array_elements(L.j->'units') e WHERE e->>'unit_code' IN ('GF-114','GF-120','GF-121','GF-178','GF-185')),
  'totals', (SELECT L.j->'totals' FROM L),
  'units_off_list', (SELECT jsonb_agg(e->>'unit_code' ORDER BY e->>'unit_code') FROM L, jsonb_array_elements(L.j->'units') e WHERE (e->>'difference')::numeric <> 0),
  'saf29', (SELECT jsonb_build_object('recd', total_received, 'tokens', token_numbers, 'n_receipts', jsonb_array_length(receipts), 'dp_balance', dp_balance, 'net', net_price, 'dp', dp_amount)
     FROM public.sale_approval_forms WHERE id = '470d50e2-28d7-496d-ab76-8b37eb2b2d03'),
  'money178', public._saf_money('${co}', 'GF-178'),
  'money120', public._saf_money('${co}', 'GF-120')->'total',
  'receipt_register_rows', (SELECT count(*) FROM public._nf_token_alloc('${co}', NULL)),
  'nf_legs', (SELECT count(*) FROM public.nf_voucher_legs WHERE company_id = '${co}')))`;
const q = async sql => (await (await fetch(`https://api.supabase.com/v1/projects/${REF}/database/query`, { method: 'POST',
  headers: { Authorization: `Bearer ${TOKEN}`, 'Content-Type': 'application/json' }, body: JSON.stringify({ query: sql }) })).text());
(async () => {
  const before = JSON.parse(await q(`SELECT ${state} AS s`))[0].s;
  const t = await q(`BEGIN;\n${body}\nDO $d$ BEGIN RAISE EXCEPTION 'DRYRUN_RESULT %', ${state}; END $d$;`);
  const m = t.match(/DRYRUN_RESULT (\{.*?\})(\\n|")/);
  const after = m ? JSON.parse(m[1].replace(/\\"/g, '"')) : t.slice(0, 1500);
  const still = JSON.parse(await q(`SELECT to_regclass('public.unit_token_moves') IS NULL AS gone`))[0].gone;
  console.log(JSON.stringify({ before, after, rolled_back: still }, null, 1));
})();
