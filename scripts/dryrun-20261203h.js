#!/usr/bin/env node
/* Dry run of 20261203h (the ledger login no longer reads the Unit-wise Token Ledger). Runs the migration inside BEGIN, then as
   Sharose's login calls the token ledger and two reports that must stay refused; a DO block raises the result, the
   error aborts the transaction and nothing stays. */
const fs = require('fs'), path = require('path');
const { REF, TOKEN } = require('./_sbq');
const body = fs.readFileSync(path.join(__dirname, '..', 'supabase', 'migrations', '20261203h_nf_ledger_role_no_token_ledger.sql'), 'utf8');
const co = '96d210e7-e63b-4ef0-b1d0-74e622eac7ce';
const sql = `BEGIN;
${body}
DO $d$
DECLARE r jsonb := '{}'; x jsonb;
BEGIN
  PERFORM set_config('request.jwt.claims', '{"sub":"671bc3d9-f794-4e75-ab18-8fab2feb1466","role":"authenticated"}', true);
  SET LOCAL ROLE authenticated;
  x := public.nf_get_token_register('${co}', NULL, NULL);
  r := r || jsonb_build_object('token_ledger_keys', (SELECT jsonb_agg(k) FROM jsonb_object_keys(x) k), 'size', length(x::text));
  BEGIN x := public.nf_get_trial_balance('${co}', NULL); r := r || '{"tb":"ALLOWED"}'; EXCEPTION WHEN others THEN r := r || jsonb_build_object('tb', SQLERRM); END;
  BEGIN x := public.nf_get_receipt_register('${co}', NULL, NULL); r := r || '{"receipts":"ALLOWED"}'; EXCEPTION WHEN others THEN r := r || jsonb_build_object('receipts', SQLERRM); END;
  BEGIN x := public.nf_get_group_balances('${co}', NULL, NULL); r := r || '{"group":"ALLOWED"}'; EXCEPTION WHEN others THEN r := r || jsonb_build_object('group', SQLERRM); END;
  RESET ROLE;
  RAISE EXCEPTION 'DRYRUN_RESULT %', r;
END $d$;`;
(async () => {
  const t = await (await fetch(`https://api.supabase.com/v1/projects/${REF}/database/query`, { method: 'POST',
    headers: { Authorization: `Bearer ${TOKEN}`, 'Content-Type': 'application/json' }, body: JSON.stringify({ query: sql }) })).text();
  const m = t.match(/DRYRUN_RESULT (\{.*?\})(\n|")/);
  console.log(m ? JSON.stringify(JSON.parse(m[1].replace(/\\"/g, '"')), null, 1) : t.slice(0, 2000));
})();
