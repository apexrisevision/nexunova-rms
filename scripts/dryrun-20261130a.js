#!/usr/bin/env node
/* Dry run of 20261130a: runs the migration and the checks in ONE request that ends in RAISE EXCEPTION, so nothing stays. */
const fs = require('fs'), path = require('path');
const { REF, TOKEN } = require('./_sbq');
const body = fs.readFileSync(path.join(__dirname, '..', 'supabase', 'migrations', '20261130a_hafiz_shah_islam_unit_shift.sql'), 'utf8');
const co = '96d210e7-e63b-4ef0-b1d0-74e622eac7ce';
const U = `('a799286b-af2a-48f7-9868-ed75ff07534e','4514b6e9-0d1e-4321-a996-fc8f96423c9c','cb4f9d0b-6b15-4f16-be31-ded530a7cb45','90f4d3fc-317a-482d-b80a-a5199811b3ea','efbe0d72-b26d-4a54-8a97-0f935e7b5077')`;
const state = `SELECT jsonb_build_object(
  'units', (SELECT jsonb_object_agg(u.unit_no, jsonb_build_object('st', c.status_name, 'area', u.area, 'price', u.base_price,
      'sale', (SELECT s.sale_number FROM public.sales s WHERE s.unit_id = u.id AND s.status = 'active'),
      'holds', (SELECT jsonb_agg(jsonb_build_object('st', r.status, 'tag', t.status_name, 'tok', r.token_amount, 'tr', r.token_received, 'client', r.client_name) ORDER BY r.created_at)
                  FROM public.reservations r LEFT JOIN public.category_unit_statuses t ON t.id = r.unit_status_id
                 WHERE r.unit_id = u.id AND (r.status = 'active' OR r.token_amount > 0 OR r.updated_at > now() - interval '1 minute'))))
     FROM public.units u JOIN public.category_unit_statuses c ON c.id = u.status_id WHERE u.id IN ${U}),
  'sale', (SELECT jsonb_build_object('unit', u.unit_no, 'net', s.net_amount, 'resale', s.is_resale, 'saf', s.saf_id,
      'paid', (SELECT sum(amount) FROM public.payments WHERE sale_id = s.id AND status = 'received'),
      'inst', (SELECT count(*) FROM public.installments WHERE sale_id = s.id))
     FROM public.sales s JOIN public.units u ON u.id = s.unit_id WHERE s.id = '3bee194c-81c5-4ab1-b2de-b83c85379118'),
  'saf29', (SELECT jsonb_build_object('unit', unit_code, 'res', reservation_id, 'st', status) FROM public.sale_approval_forms WHERE id = '470d50e2-28d7-496d-ab76-8b37eb2b2d03'),
  'saf28', (SELECT jsonb_build_object('unit', unit_code, 'st', status) FROM public.sale_approval_forms WHERE id = 'f203dc15-f045-4cd2-964c-c4ae7897477d'),
  'nf21100', (SELECT sum(l.credit - l.debit) FROM public.nf_voucher_legs l JOIN public.nf_vouchers v ON v.id = l.voucher_id
     WHERE v.company_id = '${co}' AND v.status = 'POSTED' AND l.account_code = '21100'),
  'res_tokens', (SELECT sum(token_amount) FROM public.reservations WHERE company_id = '${co}' AND status = 'active' AND token_received),
  'sale_paid', (SELECT sum(p.amount) FROM public.payments p JOIN public.sales s ON s.id = p.sale_id
     WHERE s.company_id = '${co}' AND s.status = 'active' AND p.status = 'received'),
  'token_flag_mismatch', (SELECT count(*) FROM public.reservations WHERE company_id = '${co}' AND status = 'active' AND ((token_amount > 0) <> token_received)))`;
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
