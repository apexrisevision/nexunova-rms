#!/usr/bin/env node
/* Dry run of 20261201a (JV-0029 reclass, JV-000033 delete). Runs the migration inside BEGIN, fires the deferred
   balance checks (SET CONSTRAINTS ALL IMMEDIATE), then a DO block raises the after-state: the error aborts the
   transaction and nothing stays. The before-state is read first, on its own. */
const fs = require('fs'), path = require('path');
const { REF, TOKEN } = require('./_sbq');
const body = fs.readFileSync(path.join(__dirname, '..', 'supabase', 'migrations', '20261201a_jv0029_reclass_to_construction.sql'), 'utf8');
const co = '96d210e7-e63b-4ef0-b1d0-74e622eac7ce';
const state = `(SELECT jsonb_build_object(
  'jv29', (SELECT jsonb_agg(jsonb_build_object('line', l.line_no, 'acct', l.account_code, 'dr', l.debit, 'cr', l.credit,
             'party', (SELECT p.name FROM public.nf_parties p WHERE p.id = l.party_id), 'memo', l.memo, 'updated_by', l.updated_by) ORDER BY l.line_no)
             FROM public.nf_voucher_legs l WHERE l.voucher_id = '7fde7386-36da-42f8-98e0-85088b182922'),
  'jv33', (SELECT count(*) FROM public.nf_vouchers WHERE id = 'a0c05ea9-80f4-4d6d-8862-b27bb14bdb06'),
  'bal', (SELECT jsonb_object_agg(account_code, s) FROM (SELECT l.account_code, sum(l.debit - l.credit) s FROM public.nf_voucher_legs l
             JOIN public.nf_vouchers v ON v.id = l.voucher_id WHERE v.company_id = '${co}' AND v.status = 'POSTED'
              AND l.account_code IN ('70100','52500','22100') GROUP BY 1) x),
  'tb', (SELECT jsonb_build_object('dr', sum(l.debit), 'cr', sum(l.credit), 'vouchers', count(DISTINCT v.id)) FROM public.nf_voucher_legs l
             JOIN public.nf_vouchers v ON v.id = l.voucher_id WHERE v.company_id = '${co}' AND v.status = 'POSTED'),
  'tb_hash', (SELECT md5(string_agg(account_code || ':' || s, ',' ORDER BY account_code)) FROM (SELECT l.account_code, sum(l.debit - l.credit) s
             FROM public.nf_voucher_legs l JOIN public.nf_vouchers v ON v.id = l.voucher_id WHERE v.company_id = '${co}' AND v.status = 'POSTED' GROUP BY 1) x),
  'audit_new', (SELECT jsonb_agg(jsonb_build_object('entity', entity, 'action', action, 'actor', actor_name, 'reason', reason,
             'before_acct', before->>'account_code', 'after_acct', after->>'account_code', 'voucher', COALESCE(before->>'voucher_no', after->>'voucher_no')) ORDER BY id)
             FROM public.nf_audit WHERE company_id = '${co}' AND at >= now())))`;
const q = async sql => (await (await fetch(`https://api.supabase.com/v1/projects/${REF}/database/query`, { method: 'POST',
  headers: { Authorization: `Bearer ${TOKEN}`, 'Content-Type': 'application/json' }, body: JSON.stringify({ query: sql }) })).text());
(async () => {
  const before = JSON.parse(await q(`SELECT ${state} AS s`))[0].s;
  const t = await q(`BEGIN;\n${body}\nSET CONSTRAINTS ALL IMMEDIATE;\nDO $d$ BEGIN RAISE EXCEPTION 'DRYRUN_RESULT %', ${state}; END $d$;`);
  const m = t.match(/DRYRUN_RESULT (\{.*?\})(\\n|")/);
  const after = m ? JSON.parse(m[1].replace(/\\"/g, '"')) : t.slice(0, 2000);
  const still = JSON.parse(await q(`SELECT ${state} AS s`))[0].s;
  console.log(JSON.stringify({ before, after, rolled_back: JSON.stringify(still) === JSON.stringify(before) }, null, 1));
})();
