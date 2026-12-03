#!/usr/bin/env node
/* Dry run of 20261203a (NF ledger-only role for Sharose). Runs the migration inside BEGIN, then as Sharose's own login
   (transaction-local JWT claims, role authenticated so the table policies apply) calls the three ledger functions and
   every other report; a DO block raises the result, the error aborts the transaction and nothing stays. */
const fs = require('fs'), path = require('path');
const { REF, TOKEN } = require('./_sbq');
const body = fs.readFileSync(path.join(__dirname, '..', 'supabase', 'migrations', '20261203a_nf_ledger_only_role.sql'), 'utf8');
const co = '96d210e7-e63b-4ef0-b1d0-74e622eac7ce', sharose = '671bc3d9-f794-4e75-ab18-8fab2feb1466';
const rashidParty = 'c59ffb64-770d-44c1-98f2-fb146b56f6a3';
const refused = ['nf_get_trial_balance(c, NULL)', 'nf_get_pl(c, NULL, NULL)', 'nf_get_balance_sheet(c, NULL)', "nf_get_ledger(c, '10100', NULL, NULL)",
  'nf_get_journal(c, NULL, NULL)', 'nf_get_day(c, NULL)', 'nf_jv_list(c, NULL, NULL)', 'nf_get_group_balances(c, NULL, NULL)',
  'nf_get_token_register(c, NULL, NULL)', 'nf_get_receipt_register(c, NULL, NULL)', 'nf_get_cash_bank_movement(c, NULL, NULL)',
  'nf_list_heads(c)', 'nf_list_days(c, NULL, NULL)', 'nf_unallocated_tokens(c)'];
const sql = `BEGIN;
${body}
DO $d$
DECLARE c uuid := '${co}'; r jsonb := '{}'; x jsonb; t text; bal jsonb; st jsonb;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', '${sharose}', 'role', 'authenticated')::text, true);
  SET LOCAL ROLE authenticated;
  r := r || jsonb_build_object('context', (SELECT jsonb_path_query_array(public.nf_get_context(), '$.memberships[*] ? (@.company_id == "${co}")')));
  r := r || jsonb_build_object('parties', jsonb_array_length(public.nf_list_all_parties(c)));
  bal := public.nf_get_party_balances(c, NULL);
  r := r || jsonb_build_object('balances_rows', jsonb_array_length(bal),
     'balances_with_entries', (SELECT count(*) FROM jsonb_array_elements(bal) e WHERE (e->>'entries')::int > 0),
     'balances_sum', (SELECT sum((e->>'balance')::numeric) FROM jsonb_array_elements(bal) e),
     'rashid_row', (SELECT e FROM jsonb_array_elements(bal) e WHERE e->>'id' = '${rashidParty}'));
  st := public.nf_get_party_statement(c, '${rashidParty}', NULL, NULL);
  r := r || jsonb_build_object('rashid_stmt_closing', st->'closing', 'rashid_stmt_entries', jsonb_array_length(st->'entries'));
  ${refused.map(f => `BEGIN x := to_jsonb(public.${f}); r := r || jsonb_build_object('${f.split('(')[0]}', 'ALLOWED'); EXCEPTION WHEN others THEN r := r || jsonb_build_object('${f.split('(')[0]}', SQLERRM); END;`).join('\n  ')}
  r := r || jsonb_build_object('tbl_vouchers', (SELECT count(*) FROM public.nf_vouchers), 'tbl_legs', (SELECT count(*) FROM public.nf_voucher_legs),
     'tbl_days', (SELECT count(*) FROM public.nf_days), 'tbl_accounts', (SELECT count(*) FROM public.nf_accounts), 'tbl_parties', (SELECT count(*) FROM public.nf_parties));
  BEGIN PERFORM public.nf_save_line('e4da11d4-89d7-43ae-b502-255be2e939a6', NULL, 'IN', NULL, 'x', '12610', 'P-W', 'Cash', 1, NULL, NULL); r := r || '{"save_line":"ALLOWED"}';
  EXCEPTION WHEN others THEN r := r || jsonb_build_object('save_line', SQLERRM); END;
  RESET ROLE;
  -- Rashid still sees everything
  PERFORM set_config('request.jwt.claims', json_build_object('sub', '315f2852-852f-4653-9253-a5a27a7828c8', 'role', 'authenticated')::text, true);
  SET LOCAL ROLE authenticated;
  r := r || jsonb_build_object('rashid_tb_ok', public.nf_get_trial_balance(c, NULL) IS NOT NULL, 'rashid_balances', jsonb_array_length(public.nf_get_party_balances(c, NULL)),
     'rashid_tbl_vouchers', (SELECT count(*) FROM public.nf_vouchers));
  RESET ROLE;
  r := r || jsonb_build_object('anon_exec', has_function_privilege('anon', 'public.nf_get_party_balances(uuid,date)', 'EXECUTE'),
     'member', (SELECT to_jsonb(m) - 'created_at' - 'created_by' FROM public.nf_members m WHERE company_id = c AND user_id = '${sharose}'),
     'audit_member', (SELECT count(*) FROM public.nf_audit WHERE at >= now()));
  RAISE EXCEPTION 'DRYRUN_RESULT %', r;
END $d$;`;
(async () => {
  const t = await (await fetch(`https://api.supabase.com/v1/projects/${REF}/database/query`, { method: 'POST',
    headers: { Authorization: `Bearer ${TOKEN}`, 'Content-Type': 'application/json' }, body: JSON.stringify({ query: sql }) })).text();
  const m = t.match(/DRYRUN_RESULT (\{.*?\})(\n|")/);
  console.log(m ? JSON.stringify(JSON.parse(m[1].replace(/\\"/g, '"')), null, 1) : t.slice(0, 3000));
  const chk = await (await fetch(`https://api.supabase.com/v1/projects/${REF}/database/query`, { method: 'POST',
    headers: { Authorization: `Bearer ${TOKEN}`, 'Content-Type': 'application/json' },
    body: JSON.stringify({ query: `SELECT role, active, to_regprocedure('public.nf_get_party_balances(uuid,date)') IS NOT NULL AS fn FROM public.nf_members WHERE user_id = '${sharose}'` }) })).text();
  console.log('after rollback:', chk);
})();
