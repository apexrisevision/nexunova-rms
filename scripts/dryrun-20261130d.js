#!/usr/bin/env node
/* Dry run of 20261130d (SAF Modify). The migration has DDL, so it runs inside BEGIN; a closing DO block runs the
   tests as the "awami" login on SAF-0030 (GF-178, SAL-2026-0025) and raises the results: the error aborts the
   transaction and nothing stays. */
const fs = require('fs'), path = require('path');
const { REF, TOKEN } = require('./_sbq');
const body = fs.readFileSync(path.join(__dirname, '..', 'supabase', 'migrations', '20261130d_saf_modify.sql'), 'utf8');
const tests = `
DO $d$
DECLARE r jsonb; t jsonb := '{}'::jsonb; v_old uuid; v_new uuid; v_sale uuid := '3bee194c-81c5-4ab1-b2de-b83c85379118';
        v_client uuid; b jsonb; a jsonb; v_other text; v_new2 uuid;
BEGIN
  PERFORM set_config('request.jwt.claims', '{"sub":"315f2852-852f-4653-9253-a5a27a7828c8","role":"authenticated"}', true);
  SELECT id INTO v_old FROM public.sale_approval_forms WHERE saf_no = 'SAF-0030' AND company_id = '96d210e7-e63b-4ef0-b1d0-74e622eac7ce';
  SELECT client_id INTO v_client FROM public.sales WHERE id = v_sale;
  b := jsonb_build_object(
    'client', (SELECT jsonb_build_object('name', full_name, 'phone', phone_primary, 'kin', next_of_kin_name) FROM public.clients WHERE id = v_client),
    'sale', (SELECT jsonb_build_object('nominee', nominee_name, 'saf', saf_id, 'agent', agent_id, 'net', net_amount, 'disc', discount, 'date', sale_date) FROM public.sales WHERE id = v_sale),
    'inst', (SELECT jsonb_build_object('n', count(*), 'sum', sum(amount_due)) FROM public.installments WHERE sale_id = v_sale),
    'paid', (SELECT sum(amount) FROM public.payments WHERE sale_id = v_sale AND status = 'received'));

  -- forms that could not be modified because they miss something the form now asks for
  t := t || jsonb_build_object('current_forms_blocked', (SELECT jsonb_agg(jsonb_build_object('saf', f.saf_no, 'unit', f.unit_code, 'p', p.p))
        FROM public.sale_approval_forms f, LATERAL (SELECT public._saf_problems(to_jsonb(f) || jsonb_build_object('schedule_total',
              (SELECT COALESCE(sum((e->>'amount_due')::numeric), 0) FROM jsonb_array_elements(f.schedule_json) e))) p) p
       WHERE f.status = 'approved' AND f.sale_id IS NOT NULL AND f.superseded_by IS NULL AND jsonb_array_length(p.p) > 0));

  r := public.saf_modify_start(v_old);
  t := t || jsonb_build_object('1_start', jsonb_build_object('ok', r->'success', 'no', r#>>'{saf,saf_no}', 'st', r#>>'{saf,status}', 'mod', r#>>'{saf,modifies_sale_id}'));
  v_new := (r#>>'{saf,id}')::uuid;
  r := public.saf_modify_start(v_old);
  t := t || jsonb_build_object('2_start_again', jsonb_build_object('ok', r->'success', 'existing', r->'existing', 'same', (r#>>'{saf,id}')::uuid = v_new));

  r := public.saf_save(v_new, '{"discount_amount": 999999, "sale_date": "2026-01-01", "plan_type": "full_100", "buyer_phone": "0300-1112223", "nominee": {"name": "Test Nominee", "relation": "Brother", "cnic": "37405-2326276-5", "phone": "0332-0966249", "address": "Kuki Khel Khatia Khel, Post Office Jamrud, Shah Kas, Tehsil Jamrud, District Khyber"}}'::jsonb, true);
  t := t || jsonb_build_object('3_save', jsonb_build_object('ok', r->'success', 'disc', r#>>'{saf,discount_amount}', 'plan', r#>>'{saf,plan_type}',
        'date', r#>>'{saf,sale_date}', 'phone', r#>>'{saf,buyer_phone}', 'problems', r#>'{saf,problems}'));

  r := public.saf_submit(v_new);
  t := t || jsonb_build_object('4_plain_submit_refused', r->>'error');
  r := public.saf_modify_submit(v_new, 'short');
  t := t || jsonb_build_object('5_short_reason', r->>'error');

  r := public.saf_modify_submit(v_new, 'Dry run: buyer phone and nominee corrected');
  t := t || jsonb_build_object('6_submit', jsonb_build_object('ok', r->'success', 'msg', r->>'message', 'changes', r->'changes', 'st', r#>>'{saf,status}',
        'sale', r#>>'{saf,sale_number}', 'hash', r#>>'{saf,snapshot_hash}' IS NOT NULL));
  a := jsonb_build_object(
    'client', (SELECT jsonb_build_object('name', full_name, 'phone', phone_primary, 'kin', next_of_kin_name) FROM public.clients WHERE id = v_client),
    'sale', (SELECT jsonb_build_object('nominee', nominee_name, 'saf', saf_id, 'agent', agent_id, 'net', net_amount, 'disc', discount, 'date', sale_date) FROM public.sales WHERE id = v_sale),
    'inst', (SELECT jsonb_build_object('n', count(*), 'sum', sum(amount_due)) FROM public.installments WHERE sale_id = v_sale),
    'paid', (SELECT sum(amount) FROM public.payments WHERE sale_id = v_sale AND status = 'received'));
  t := t || jsonb_build_object('7_before', b, '7_after', a, '7_sale_saf_is_new', (a#>>'{sale,saf}')::uuid = v_new,
        'old_status', (SELECT status || ' by ' || (SELECT saf_no FROM public.sale_approval_forms x WHERE x.id = o.superseded_by) FROM public.sale_approval_forms o WHERE o.id = v_old),
        'audit', (SELECT jsonb_agg(table_name || ':' || action || ':' || COALESCE(array_to_string(changed_fields, ','), '') || ' | ' || COALESCE(reason, '') || ' | ' || COALESCE(changed_by_name, ''))
                    FROM public.audit_logs WHERE changed_at >= now() AND table_name IN ('clients','sales')));

  r := public.saf_modify_start(v_old);
  t := t || jsonb_build_object('8_old_form_refused', r->>'error');

  -- another client's CNIC
  r := public.saf_modify_start(v_new); v_new2 := (r#>>'{saf,id}')::uuid;
  SELECT cnic INTO v_other FROM public.clients WHERE company_id = '96d210e7-e63b-4ef0-b1d0-74e622eac7ce' AND id <> v_client
     AND length(regexp_replace(COALESCE(cnic, ''), '[^0-9]', '', 'g')) = 13 LIMIT 1;
  r := public.saf_modify_submit(v_new2, 'Dry run: nothing changed yet');
  t := t || jsonb_build_object('9_nothing_changed', r->>'error');
  PERFORM public.saf_save(v_new2, jsonb_build_object('buyer_cnic', v_other), true);
  r := public.saf_modify_submit(v_new2, 'Dry run: another client CNIC');
  t := t || jsonb_build_object('10_other_cnic', r->>'error', '10_msg', r->>'message');
  r := public.saf_cancel(v_new2);
  t := t || jsonb_build_object('11_discard', r->'success', '11_new_still_current',
        (SELECT status FROM public.sale_approval_forms WHERE id = v_new) || '/' || (SELECT saf_id = v_new FROM public.sales WHERE id = v_sale)::text);
  RAISE EXCEPTION 'DRYRUN_RESULT %', t;
END $d$;`;
const q = async sql => (await (await fetch(`https://api.supabase.com/v1/projects/${REF}/database/query`, { method: 'POST',
  headers: { Authorization: `Bearer ${TOKEN}`, 'Content-Type': 'application/json' }, body: JSON.stringify({ query: sql }) })).text());
(async () => {
  const t = await q(`BEGIN;\n${body}\n${tests}`);
  const m = t.match(/DRYRUN_RESULT (\{.*?\})(\\n|")/);
  const out = m ? JSON.parse(m[1].replace(/\\"/g, '"').replace(/\\\\/g, '\\')) : t.slice(0, 3000);
  const still = JSON.parse(await q(`SELECT (SELECT count(*) FROM information_schema.columns WHERE table_name = 'sale_approval_forms' AND column_name = 'modify_reason') AS cols,
     (SELECT status FROM public.sale_approval_forms WHERE saf_no = 'SAF-0030' AND company_id = '96d210e7-e63b-4ef0-b1d0-74e622eac7ce') AS saf30`))[0];
  console.log(JSON.stringify({ result: out, rolled_back: still }, null, 1));
})();
