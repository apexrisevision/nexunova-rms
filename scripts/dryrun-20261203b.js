#!/usr/bin/env node
/* Dry run of 20261203b (SAF Modify: a new CNIC moves only this unit to a new client; GF-112 / GF-176 put right).
   Runs the migration inside BEGIN, shows GF-112 / GF-176 after, then as Naseer's login modifies another two-unit client's
   form twice (a new CNIC on one unit, a name correction with the same CNIC on the other); a DO block raises the result,
   the error aborts the transaction and nothing stays. */
const fs = require('fs'), path = require('path');
const { REF, TOKEN } = require('./_sbq');
const body = fs.readFileSync(path.join(__dirname, '..', 'supabase', 'migrations', '20261203b_saf_modify_new_cnic_own_client.sql'), 'utf8');
const unitState = `(SELECT jsonb_agg(jsonb_build_object('unit', u.unit_no, 'sale', s.sale_number, 'client', c.client_code || ' ' || c.full_name || ' / ' || c.cnic || ' / ' || c.phone_primary,
     'father', c.father_name, 'kin', c.next_of_kin_name, 'payments', (SELECT count(*) || ' = ' || sum(p.amount) FROM public.payments p WHERE p.sale_id = s.id AND p.client_id = s.client_id)) ORDER BY u.unit_no)
   FROM public.sales s JOIN public.units u ON u.id = s.unit_id JOIN public.clients c ON c.id = s.client_id WHERE s.id IN ('5df299d8-b4f7-454c-b8dc-9648df30342f','04218390-51a7-46f1-9f47-c592be00a4b5'))`;
const sql = `BEGIN;
${body}
DO $d$
DECLARE r jsonb; t uuid := '10363ec2-fd80-42a0-b312-766cc2835a2c'; s1 public.sales; s2 public.sales; f1 uuid; f2 uuid; d jsonb; x jsonb; nd uuid;
BEGIN
  r := jsonb_build_object('units_after_fix', ${unitState});
  PERFORM set_config('request.jwt.claims', '{"sub":"1597cdba-e400-4429-a720-aef72c91e69f","role":"authenticated"}', true);
  SELECT * INTO s1 FROM public.sales WHERE client_id = t AND status = 'active' ORDER BY sale_number LIMIT 1;
  SELECT * INTO s2 FROM public.sales WHERE client_id = t AND status = 'active' ORDER BY sale_number DESC LIMIT 1;
  r := r || jsonb_build_object('test_before', (SELECT jsonb_build_object('client', client_code || ' ' || full_name || ' ' || cnic) FROM public.clients WHERE id = t),
     'sales', jsonb_build_array(s1.sale_number, s2.sale_number));
  -- (a) new CNIC on unit 1
  d := public.saf_modify_start(s1.saf_id); r := r || jsonb_build_object('start_a', d->'success', 'start_a_err', d->'message');
  SELECT id INTO nd FROM public.sale_approval_forms WHERE supersedes_id = s1.saf_id AND status = 'draft';
  UPDATE public.sale_approval_forms SET buyer_name = 'Test Buyer New', buyer_cnic = '99999-9999999-1', buyer_name_reason = 'dry run test' WHERE id = nd;
  x := public.saf_modify_submit(nd, 'dry run: a different buyer on this unit');
  r := r || jsonb_build_object('submit_a', x->'success', 'submit_a_msg', x->'message', 'changes_a', (SELECT jsonb_agg(e->>'label' || ': ' || COALESCE(e->>'old','-') || ' -> ' || COALESCE(e->>'new','-')) FROM jsonb_array_elements(x->'changes') e),
     'after_a', (SELECT jsonb_agg(s.sale_number || ' -> ' || c.client_code || ' ' || c.full_name || ' ' || c.cnic || ' kin ' || COALESCE(c.next_of_kin_name,'-') ORDER BY s.sale_number)
                 FROM public.sales s JOIN public.clients c ON c.id = s.client_id WHERE s.id IN (s1.id, s2.id)),
     'pay_a', (SELECT count(*) FILTER (WHERE p.client_id = (SELECT client_id FROM public.sales WHERE id = s1.id)) || ' of ' || count(*) FROM public.payments p WHERE p.sale_id = s1.id));
  -- (b) same CNIC, name corrected, on unit 2 (now the old client's only unit)
  d := public.saf_modify_start(s2.saf_id);
  SELECT id INTO nd FROM public.sale_approval_forms WHERE supersedes_id = s2.saf_id AND status = 'draft';
  UPDATE public.sale_approval_forms SET buyer_name = buyer_name || ' Corrected', buyer_name_reason = 'dry run test' WHERE id = nd;
  x := public.saf_modify_submit(nd, 'dry run: spelling corrected');
  r := r || jsonb_build_object('submit_b', x->'success', 'submit_b_msg', x->'message',
     'after_b', (SELECT jsonb_agg(s.sale_number || ' -> ' || c.client_code || ' ' || c.full_name || ' ' || c.cnic ORDER BY s.sale_number)
                 FROM public.sales s JOIN public.clients c ON c.id = s.client_id WHERE s.id IN (s1.id, s2.id)));
  RAISE EXCEPTION 'DRYRUN_RESULT %', r;
END $d$;`;
const q = async s => (await (await fetch(`https://api.supabase.com/v1/projects/${REF}/database/query`, { method: 'POST',
  headers: { Authorization: `Bearer ${TOKEN}`, 'Content-Type': 'application/json' }, body: JSON.stringify({ query: s }) })).text());
(async () => {
  console.log('before:', await q(`SELECT ${unitState} AS u`));
  const t = await q(sql);
  const m = t.match(/DRYRUN_RESULT (\{.*?\})(\n|")/);
  console.log(m ? JSON.stringify(JSON.parse(m[1].replace(/\\"/g, '"')), null, 1) : t.slice(0, 3000));
  console.log('after rollback:', await q(`SELECT ${unitState} AS u`));
})();
