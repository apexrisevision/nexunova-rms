#!/usr/bin/env node
/* Dry run of 20261203c (supplier / staff kinds; paid and balance apart on Party Ledgers). Runs the migration inside
   BEGIN, lists every party whose kind changed, the new-party kind per head, and Party Ledgers rows as Sharose's login;
   a DO block raises the result, the error aborts the transaction and nothing stays. */
const fs = require('fs'), path = require('path');
const { REF, TOKEN } = require('./_sbq');
const body = fs.readFileSync(path.join(__dirname, '..', 'supabase', 'migrations', '20261203c_nf_supplier_parties.sql'), 'utf8');
const co = '96d210e7-e63b-4ef0-b1d0-74e622eac7ce';
const sql = `CREATE TEMP TABLE _k AS SELECT id, name, kind FROM public.nf_parties WHERE company_id = '${co}';
BEGIN;
${body}
DO $d$
DECLARE r jsonb; b jsonb;
BEGIN
  r := jsonb_build_object('changed', (SELECT jsonb_object_agg(k.kind || ' -> ' || p.kind, x.names) FROM (
          SELECT k.kind || ' -> ' || p.kind AS t, jsonb_agg(p.name ORDER BY p.name) names FROM public.nf_parties p JOIN _k k ON k.id = p.id
           WHERE p.kind <> k.kind GROUP BY 1) x JOIN LATERAL (SELECT split_part(x.t, ' -> ', 1) AS kind) k ON true JOIN LATERAL (SELECT split_part(x.t, ' -> ', 2) AS kind) p ON true),
     'kinds_after', (SELECT jsonb_object_agg(kind, n) FROM (SELECT kind, count(*) n FROM public.nf_parties WHERE company_id = '${co}' GROUP BY 1) z),
     'kind_for', jsonb_build_object('21100', public.nf_party_kind_for_head('${co}', '21100'), '52100', public.nf_party_kind_for_head('${co}', '52100'),
        '70100', public.nf_party_kind_for_head('${co}', '70100'), '12200', public.nf_party_kind_for_head('${co}', '12200'),
        '15100', public.nf_party_kind_for_head('${co}', '15100'), '12610', public.nf_party_kind_for_head('${co}', '12610'), '40100', public.nf_party_kind_for_head('${co}', '40100')),
     'audit_rows', (SELECT count(*) FROM public.nf_audit WHERE entity = 'nf_parties' AND at >= now()));
  PERFORM set_config('request.jwt.claims', '{"sub":"671bc3d9-f794-4e75-ab18-8fab2feb1466","role":"authenticated"}', true);
  b := public.nf_get_party_balances('${co}', NULL);
  r := r || jsonb_build_object('sample', (SELECT jsonb_agg(e->>'name' || ' [' || (e->>'kind') || '] paid ' || (e->>'paid') || ' bal ' || (e->>'balance'))
          FROM jsonb_array_elements(b) e WHERE e->>'name' IN ('Afridi Water Supply','Nomi Steel','Rashid Manzoor','Engineer Hamza','Karkhano Landlord - Nasir / Saqib','FMH','Abdul Qahar','Sharose','Syed Yousaf Shah')),
     'totals', (SELECT jsonb_build_object('rows', count(*), 'paid', sum((e->>'paid')::numeric), 'bal', sum((e->>'balance')::numeric), 'dr_minus_cr', sum((e->>'debit')::numeric - (e->>'credit')::numeric)) FROM jsonb_array_elements(b) e));
  RAISE EXCEPTION 'DRYRUN_RESULT %', r;
END $d$;`;
(async () => {
  const t = await (await fetch(`https://api.supabase.com/v1/projects/${REF}/database/query`, { method: 'POST',
    headers: { Authorization: `Bearer ${TOKEN}`, 'Content-Type': 'application/json' }, body: JSON.stringify({ query: sql }) })).text();
  const m = t.match(/DRYRUN_RESULT (\{.*?\})(\n|")/);
  console.log(m ? JSON.stringify(JSON.parse(m[1].replace(/\\"/g, '"')), null, 1) : t.slice(0, 3000));
})();
