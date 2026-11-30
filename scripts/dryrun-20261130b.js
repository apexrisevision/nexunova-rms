#!/usr/bin/env node
/* Dry run of 20261130b: runs the migration and the checks in ONE request that ends in RAISE EXCEPTION, so nothing stays. */
const fs = require('fs'), path = require('path');
const { REF, TOKEN } = require('./_sbq');
const body = fs.readFileSync(path.join(__dirname, '..', 'supabase', 'migrations', '20261130b_saf_for_gf178.sql'), 'utf8');
const co = '96d210e7-e63b-4ef0-b1d0-74e622eac7ce';
const U = `('a799286b-af2a-48f7-9868-ed75ff07534e','4514b6e9-0d1e-4321-a996-fc8f96423c9c','cb4f9d0b-6b15-4f16-be31-ded530a7cb45','90f4d3fc-317a-482d-b80a-a5199811b3ea','efbe0d72-b26d-4a54-8a97-0f935e7b5077')`;
const state = `SELECT jsonb_build_object(
  'safs', (SELECT jsonb_agg(jsonb_build_object('no', f.saf_no, 'st', f.status, 'unit', f.unit_code, 'sale', s.sale_number, 'sup', (SELECT saf_no FROM public.sale_approval_forms WHERE id = f.supersedes_id),
      'sup_by', (SELECT saf_no FROM public.sale_approval_forms WHERE id = f.superseded_by), 'net', f.net_price, 'disc', f.discount_amount, 'recd', f.total_received, 'tokens', f.token_numbers,
      'by', f.approved_by_name, 'pdf', f.pdf_path IS NOT NULL, 'hash_ok', f.snapshot_hash = encode(sha256(convert_to(f.snapshot::text, 'UTF8')), 'hex'), 'snap_unit', f.snapshot->>'unit_code') ORDER BY f.saf_no)
     FROM public.sale_approval_forms f LEFT JOIN public.sales s ON s.id = f.sale_id WHERE f.company_id = '${co}' AND f.sale_id = '3bee194c-81c5-4ab1-b2de-b83c85379118'),
  'sale_saf', (SELECT f.saf_no FROM public.sales s JOIN public.sale_approval_forms f ON f.id = s.saf_id WHERE s.id = '3bee194c-81c5-4ab1-b2de-b83c85379118'),
  'sale_unit', (SELECT u.unit_no FROM public.sales s JOIN public.units u ON u.id = s.unit_id WHERE s.id = '3bee194c-81c5-4ab1-b2de-b83c85379118'),
  'counter', (SELECT last_no FROM public.saf_counters WHERE company_id = '${co}'))`;
const sql = `DO $d$ DECLARE b jsonb; a jsonb; BEGIN
  b := (${state});
  ${body.replace(/^--.*$/mg, '')}
  a := (${state});
  RAISE EXCEPTION 'DRYRUN_RESULT %', jsonb_build_object('before', b, 'after', a);
END $d$;`.replace('DO $m$', '').replace('END $m$;', 'END;');
(async () => {
  const res = await fetch(`https://api.supabase.com/v1/projects/${REF}/database/query`, { method: 'POST',
    headers: { Authorization: `Bearer ${TOKEN}`, 'Content-Type': 'application/json' }, body: JSON.stringify({ query: sql }) });
  const t = await res.text();
  const m = t.match(/DRYRUN_RESULT (\{.*?\})(\\n|")/);
  console.log(m ? JSON.stringify(JSON.parse(m[1].replace(/\\"/g, '"')), null, 1) : t.slice(0, 1500));
})();
