#!/usr/bin/env node
/* Dry run of 20261203d (parties put on expense lines from the review sheet). Runs the migration inside BEGIN, fires the
   deferred checks, then raises the after-state; the error aborts the transaction and nothing stays. */
const fs = require('fs'), path = require('path');
const { REF, TOKEN } = require('./_sbq');
const body = fs.readFileSync(path.join(__dirname, '..', 'supabase', 'migrations', '20261203d_nf_expense_lines_parties.sql'), 'utf8');
const co = '96d210e7-e63b-4ef0-b1d0-74e622eac7ce';
const state = `(SELECT jsonb_build_object(
  'untagged_expense_lines', (SELECT count(*) FROM public.nf_voucher_legs l JOIN public.nf_vouchers v ON v.id = l.voucher_id JOIN public.nf_accounts a ON a.company_id = l.company_id AND a.code = l.account_code
      WHERE l.company_id = '${co}' AND v.status = 'POSTED' AND l.party_id IS NULL AND a.qb_type IN ('Cost of Goods Sold','Expense','Fixed Asset','Other Asset')),
  'parties', (SELECT jsonb_object_agg(kind, n) FROM (SELECT kind, count(*) n FROM public.nf_parties WHERE company_id = '${co}' GROUP BY 1) z),
  'days', (SELECT jsonb_object_agg(closing_no, jsonb_build_array(status, close_cash, close_petty, close_bank, reopen_count)) FROM public.nf_days WHERE company_id = '${co}' AND closing_no IN ('DC-007','DC-010','DC-012')),
  'tb', (SELECT jsonb_build_object('dr', sum(l.debit), 'cr', sum(l.credit)) FROM public.nf_voucher_legs l JOIN public.nf_vouchers v ON v.id = l.voucher_id WHERE v.company_id = '${co}' AND v.status = 'POSTED'),
  'sample', (SELECT jsonb_agg(p.name || ' paid ' || x.s ORDER BY p.name) FROM public.nf_parties p JOIN LATERAL (SELECT sum(l.debit - l.credit) s FROM public.nf_voucher_legs l WHERE l.party_id = p.id) x ON true
      WHERE p.company_id = '${co}' AND p.name IN ('Fakhar-e-Alam','PDA','Mansoor','PRF','Engineer Hamza','Ahmad Shah','Jawad')),
  'audit_new', (SELECT jsonb_object_agg(e, n) FROM (SELECT entity || ' ' || action e, count(*) n FROM public.nf_audit WHERE company_id = '${co}' AND at >= now() GROUP BY 1) z)))`;
const q = async s => (await (await fetch(`https://api.supabase.com/v1/projects/${REF}/database/query`, { method: 'POST',
  headers: { Authorization: `Bearer ${TOKEN}`, 'Content-Type': 'application/json' }, body: JSON.stringify({ query: s }) })).text());
(async () => {
  const before = JSON.parse(await q(`SELECT ${state} AS s`))[0].s;
  const t = await q(`BEGIN;\n${body}\nSET CONSTRAINTS ALL IMMEDIATE;\nDO $d$ BEGIN RAISE EXCEPTION 'DRYRUN_RESULT %', ${state}; END $d$;`);
  const m = t.match(/DRYRUN_RESULT (\{.*?\})(\n|")/);
  const after = m ? JSON.parse(m[1].replace(/\\"/g, '"')) : t.slice(0, 2500);
  const still = JSON.parse(await q(`SELECT ${state} AS s`))[0].s;
  console.log(JSON.stringify({ before, after, rolled_back: JSON.stringify(still) === JSON.stringify(before) }, null, 1));
})();
