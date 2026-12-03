#!/usr/bin/env node
/* Dry run of 20261203g (JV-000034's GF-176 lines put on Subhan Ullah). Runs the migration inside BEGIN, fires the
   deferred checks, then raises the after-state; the error aborts the transaction and nothing stays. */
const fs = require('fs'), path = require('path');
const { REF, TOKEN } = require('./_sbq');
const body = fs.readFileSync(path.join(__dirname, '..', 'supabase', 'migrations', '20261203g_jv000034_gf176_party.sql'), 'utf8');
const co = '96d210e7-e63b-4ef0-b1d0-74e622eac7ce';
const state = `(SELECT jsonb_build_object(
  'jv34_lines', (SELECT jsonb_agg(l.line_no || ' ' || l.account_code || ' Dr ' || l.debit::bigint || ' Cr ' || l.credit::bigint || ' | ' || p.name || ' | ' || l.memo ORDER BY l.line_no)
      FROM public.nf_voucher_legs l JOIN public.nf_parties p ON p.id = l.party_id WHERE l.voucher_id = '8a65a209-bede-422f-8118-de66d84d424e' AND (l.memo LIKE '%GF-176%' OR l.memo LIKE '%GF-112%')),
  'party_ledgers', (SELECT jsonb_object_agg(p.name, (SELECT jsonb_build_object('lines', count(*), 'dr', sum(l.debit), 'cr', sum(l.credit)) FROM public.nf_voucher_legs l WHERE l.party_id = p.id))
      FROM public.nf_parties p WHERE p.company_id = '${co}' AND p.name IN ('Muhammad Ishfaq', 'Subhan Ullah')),
  'tb', (SELECT jsonb_build_object('dr', sum(l.debit), 'cr', sum(l.credit)) FROM public.nf_voucher_legs l JOIN public.nf_vouchers v ON v.id = l.voucher_id WHERE v.company_id = '${co}' AND v.status = 'POSTED'),
  'acct', (SELECT jsonb_object_agg(account_code, s) FROM (SELECT l.account_code, sum(l.debit - l.credit) s FROM public.nf_voucher_legs l JOIN public.nf_vouchers v ON v.id = l.voucher_id
      WHERE v.company_id = '${co}' AND v.status = 'POSTED' AND l.account_code IN ('21100','40100') GROUP BY 1) x),
  'audit_new', (SELECT jsonb_object_agg(e, n) FROM (SELECT entity || ' ' || action e, count(*) n FROM public.nf_audit WHERE company_id = '${co}' AND at >= now() GROUP BY 1) z)))`;
const q = async s => (await (await fetch(`https://api.supabase.com/v1/projects/${REF}/database/query`, { method: 'POST',
  headers: { Authorization: `Bearer ${TOKEN}`, 'Content-Type': 'application/json' }, body: JSON.stringify({ query: s }) })).text());
(async () => {
  const before = JSON.parse(await q(`SELECT ${state} AS s`))[0].s;
  const t = await q(`BEGIN;\n${body}\nSET CONSTRAINTS ALL IMMEDIATE;\nDO $d$ BEGIN RAISE EXCEPTION 'DRYRUN_RESULT %', ${state}; END $d$;`);
  const m = t.match(/DRYRUN_RESULT (\{.*?\})(\\n|")/);
  const after = m ? JSON.parse(m[1].replace(/\\"/g, '"')) : t.slice(0, 2500);
  const still = JSON.parse(await q(`SELECT ${state} AS s`))[0].s;
  console.log(JSON.stringify({ before, after, rolled_back: JSON.stringify(still) === JSON.stringify(before) }, null, 1));
})();
