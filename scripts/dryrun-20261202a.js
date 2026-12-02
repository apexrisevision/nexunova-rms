#!/usr/bin/env node
/* Dry run of 20261202a (CRV-0054 + CPV-0062 deleted, 2,000 kept in cash against Syed Yousaf Shah). Runs the migration
   inside BEGIN, fires the deferred balance checks (SET CONSTRAINTS ALL IMMEDIATE), then a DO block raises the
   after-state: the error aborts the transaction and nothing stays. */
const fs = require('fs'), path = require('path');
const { REF, TOKEN } = require('./_sbq');
const body = fs.readFileSync(path.join(__dirname, '..', 'supabase', 'migrations', '20261202a_yousaf_loan_and_cpv0062_removed.sql'), 'utf8');
const co = '96d210e7-e63b-4ef0-b1d0-74e622eac7ce';
const state = `(SELECT jsonb_build_object(
  'bal', (SELECT jsonb_object_agg(account_code, s) FROM (SELECT l.account_code, sum(l.debit - l.credit) s FROM public.nf_voucher_legs l
             JOIN public.nf_vouchers v ON v.id = l.voucher_id WHERE v.company_id = '${co}' AND v.status = 'POSTED'
              AND l.account_code IN ('10100','12610','52500') GROUP BY 1) x),
  'tb', (SELECT jsonb_build_object('dr', sum(l.debit), 'cr', sum(l.credit), 'vouchers', count(DISTINCT v.id)) FROM public.nf_voucher_legs l
             JOIN public.nf_vouchers v ON v.id = l.voucher_id WHERE v.company_id = '${co}' AND v.status = 'POSTED'),
  'dc007', (SELECT jsonb_build_object('st', status, 'cash', close_cash, 'petty', close_petty, 'bank', close_bank, 'reopens', reopen_count,
             'vouchers', (SELECT count(*) FROM public.nf_vouchers WHERE day_id = d.id)) FROM public.nf_days d WHERE id = 'e4da11d4-89d7-43ae-b502-255be2e939a6'),
  'later_days', (SELECT jsonb_object_agg(closing_no, jsonb_build_array(close_cash, close_petty, close_bank, status)) FROM public.nf_days
             WHERE company_id = '${co}' AND business_date > '2026-10-05'),
  'gone', (SELECT count(*) FROM public.nf_vouchers WHERE id IN ('9b9e88ea-3f3a-4376-9648-2fd786676f39','7e52f2b9-e497-4b98-a859-a70f5996c475')),
  'new_crv', (SELECT jsonb_agg(jsonb_build_object('no', v.voucher_no, 'manual', v.manual_no, 'date', v.voucher_date, 'sort', v.sort, 'narr', v.narration,
             'legs', (SELECT jsonb_agg(l.account_code || ' Dr ' || l.debit::bigint || ' Cr ' || l.credit::bigint || ' ' || COALESCE((SELECT name FROM public.nf_parties WHERE id = l.party_id), '') ORDER BY l.line_no)
                        FROM public.nf_voucher_legs l WHERE l.voucher_id = v.id)))
             FROM public.nf_vouchers v WHERE v.company_id = '${co}' AND v.created_at >= now()),
  'audit_new', (SELECT jsonb_agg(entity || ' ' || action || COALESCE(' | ' || reason, '') ORDER BY id)
             FROM public.nf_audit WHERE company_id = '${co}' AND at >= now())))`;
const q = async sql => (await (await fetch(`https://api.supabase.com/v1/projects/${REF}/database/query`, { method: 'POST',
  headers: { Authorization: `Bearer ${TOKEN}`, 'Content-Type': 'application/json' }, body: JSON.stringify({ query: sql }) })).text());
(async () => {
  const before = JSON.parse(await q(`SELECT ${state} AS s`))[0].s;
  const t = await q(`BEGIN;\n${body}\nSET CONSTRAINTS ALL IMMEDIATE;\nDO $d$ BEGIN RAISE EXCEPTION 'DRYRUN_RESULT %', ${state}; END $d$;`);
  const m = t.match(/DRYRUN_RESULT (\{.*?\})(\\n|")/);
  const after = m ? JSON.parse(m[1].replace(/\\"/g, '"')) : t.slice(0, 2500);
  const still = JSON.parse(await q(`SELECT ${state} AS s`))[0].s;
  console.log(JSON.stringify({ before, after, rolled_back: JSON.stringify(still) === JSON.stringify(before) }, null, 1));
})();
