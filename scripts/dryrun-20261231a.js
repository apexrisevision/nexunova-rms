#!/usr/bin/env node
/* Dry run of 20261231a_saf_receipt_number.sql on the live RMS database, in ONE request that
   ends in RAISE, so everything rolls back.
   Before the migration it submits every plain draft that has receipts (old code), notes the
   payments and schedule, and undoes them. After the migration it does the same with the new
   code. Only manual_number may differ.
   Usage: node scripts/dryrun-20261231a.js */
const fs = require('fs'), path = require('path');
const { REF, TOKEN, q } = require('./_sbq');
const MIG = fs.readFileSync(path.join(__dirname, '..', 'supabase', 'migrations', '20261231a_saf_receipt_number.sql'), 'utf8');

// submits the drafts, returns what was made, undoes it (variables survive the sub-block)
const PHASE = tag => String.raw`
DO $p$
DECLARE co constant uuid := '96d210e7-e63b-4ef0-b1d0-74e622eac7ce';
  naseer uuid; ag uuid; d record; r jsonb; v jsonb := '[]'; s uuid; i int := 0;
BEGIN
  SELECT auth_user_id INTO naseer FROM app_users WHERE company_id = co AND username = 'naseer';
  SELECT id INTO ag FROM agents WHERE company_id = co AND status = 'active' ORDER BY agent_code LIMIT 1;
  PERFORM set_config('request.jwt.claims', json_build_object('sub', naseer, 'role', 'authenticated')::text, true);
  BEGIN
    FOR d IN SELECT * FROM sale_approval_forms WHERE company_id = co AND status = 'draft' AND transfers_sale_id IS NULL
               AND modifies_sale_id IS NULL AND jsonb_array_length(COALESCE(receipts, '[]')) > 0 ORDER BY saf_no LOOP
      i := i + 1;
      UPDATE sale_approval_forms SET buyer_name = 'Dry Buyer', buyer_relation = 'S/O', buyer_father = 'Dry Father',
             buyer_cnic = '99999-00000' || lpad(i::text, 2, '0') || '-1', buyer_phone = '03001112223', buyer_address = 'Dry',
             buyer_photo_url = 'dry', buyer_name_reason = 'dry run', nominee = NULL, agent_id = COALESCE(agent_id, ag),
             commission_pct = commission_standard_pct WHERE id = d.id;
      r := saf_submit(d.id);
      SELECT id INTO s FROM sales WHERE saf_id = d.id;
      v := v || jsonb_build_object('saf', d.saf_no, 'unit', d.unit_code, 'ok', r->>'success', 'err', r->>'message',
        'payments', (SELECT jsonb_agg(jsonb_build_object('code', p.payment_code, 'amount', p.amount, 'date', p.payment_date, 'method', p.payment_method,
              'status', p.status, 'ref', p.reference_no, 'notes', p.notes, 'cat', p.payment_category, 'r_no', p.manual_number) ORDER BY p.payment_code) FROM payments p WHERE p.sale_id = s),
        'schedule', (SELECT md5(string_agg(concat_ws('|', n.installment_type, n.due_date, n.amount_due, n.amount_paid, n.status), ';' ORDER BY n.due_date, n.installment_type, n.amount_due)) FROM installments n WHERE n.sale_id = s));
    END LOOP;
    RAISE EXCEPTION 'undo';
  EXCEPTION WHEN raise_exception THEN IF SQLERRM <> 'undo' THEN RAISE; END IF;
  END;
  INSERT INTO _dry VALUES ('${tag}', v);
END $p$;`;
const HASH = tag => `INSERT INTO _dry SELECT '${tag}', jsonb_build_object(
  'payments', (SELECT md5(string_agg((to_jsonb(p) - 'manual_number' - 'updated_at')::text, '' ORDER BY id)) FROM payments p),
  'installments', (SELECT md5(string_agg(to_jsonb(n)::text, '' ORDER BY id)) FROM installments n),
  'sales', (SELECT md5(string_agg(to_jsonb(s)::text, '' ORDER BY id)) FROM sales s),
  'drafts', (SELECT md5(string_agg((SELECT jsonb_agg(e - 'token_no') FROM jsonb_array_elements(f.receipts) e)::text || f.total_received, '' ORDER BY f.id)) FROM sale_approval_forms f WHERE status = 'draft'),
  'made_safs', (SELECT md5(string_agg(to_jsonb(f)::text, '' ORDER BY id)) FROM sale_approval_forms f WHERE status <> 'draft'));`;

const SQL = `BEGIN;
SET LOCAL lock_timeout = '5s'; SET LOCAL statement_timeout = '60s';
CREATE TEMP TABLE _dry (k text, v jsonb) ON COMMIT DROP;
CREATE TEMP TABLE _old ON COMMIT DROP AS SELECT id, manual_number FROM payments;
-- stored draft money can be older than the books: refresh with the OLD code first, so what differs later is this migration
INSERT INTO _dry SELECT 'stale', COALESCE(jsonb_agg(jsonb_build_object('saf', saf_no, 'unit', unit_code, 'stored', total_received, 'today', (public._saf_money(company_id, unit_code)->>'total')::numeric)), '[]')
  FROM sale_approval_forms WHERE status = 'draft' AND transfers_sale_id IS NULL AND modifies_sale_id IS NULL AND total_received IS DISTINCT FROM (public._saf_money(company_id, unit_code)->>'total')::numeric;
UPDATE public.sale_approval_forms SET updated_at = updated_at WHERE status = 'draft' AND transfers_sale_id IS NULL AND modifies_sale_id IS NULL;
${PHASE('old')}
${HASH('h0')}
${MIG}
${HASH('h1')}
${PHASE('new')}
DO $r$ BEGIN RAISE EXCEPTION 'DRYRUN_RESULT%', (SELECT jsonb_object_agg(k, v) FROM _dry) || jsonb_build_object(
  'overwritten', (SELECT count(*) FROM payments p JOIN _old o USING (id) WHERE o.manual_number IS NOT NULL AND o.manual_number IS DISTINCT FROM p.manual_number),
  'still_empty', (SELECT count(*) FROM payments p WHERE p.manual_number IS NULL AND p.notes ~ '^NexuFinance \\S+, received before the sale'),
  'acl', (SELECT jsonb_object_agg(p.proname, has_function_privilege('anon', p.oid, 'EXECUTE') OR has_function_privilege('authenticated', p.oid, 'EXECUTE')) FROM pg_proc p WHERE pronamespace = 'public'::regnamespace AND proname IN ('_nf_receipt_no', '_saf_money', '_saf_make_sale')),
  'draft_tokens', (SELECT jsonb_object_agg(saf_no || ' ' || unit_code, (SELECT jsonb_agg(concat(e->>'system_no', ' -> ', COALESCE(e->>'token_no', 'none'))) FROM jsonb_array_elements(receipts) e)) FROM sale_approval_forms WHERE status = 'draft'),
  'filled', (SELECT jsonb_agg(jsonb_build_array(p.payment_code, u.unit_no, o.manual_number, p.manual_number, p.status) ORDER BY p.payment_code)
     FROM payments p JOIN _old o USING (id) LEFT JOIN sales s ON s.id = p.sale_id LEFT JOIN units u ON u.id = s.unit_id WHERE o.manual_number IS DISTINCT FROM p.manual_number)); END $r$;`;

(async () => {
  const res = await fetch(`https://api.supabase.com/v1/projects/${REF}/database/query`, { method: 'POST',
    headers: { Authorization: `Bearer ${TOKEN}`, 'Content-Type': 'application/json' }, body: JSON.stringify({ query: SQL }) });
  const text = await res.text();
  let msg = text; try { msg = JSON.parse(text).message || text; } catch (e) {}
  const at = msg.indexOf('DRYRUN_RESULT');
  if (at < 0) { console.log('NO RESULT', msg.slice(0, 1500)); process.exit(1); }
  const body = msg.slice(at + 13), x = JSON.parse(body.slice(0, body.lastIndexOf('}', body.indexOf('\nCONTEXT') < 0 ? undefined : body.indexOf('\nCONTEXT')) + 1));
  let bad = 0; const t = (n, ok, more) => { if (!ok) bad++; console.log((ok ? 'PASS ' : 'FAIL ') + n + (more ? ' - ' + more : '')); };
  console.log('Back-fill:', x.filled.length, 'payments; still empty:', x.still_empty);
  x.filled.forEach(r => console.log('  ' + r[0], r[1], (r[2] || 'empty') + ' -> ' + r[3], r[4]));
  console.log('Drafts whose stored money is behind the books (the refresh corrects them):', JSON.stringify(x.stale));
  const got = c => (x.filled.find(r => r[0] === c) || [])[3];
  t('LG-13 = 330, FF-108 and FF-184 = 138/140', got('PAY-2612-0007') === '330' && got('PAY-2611-0033') === '138/140' && got('PAY-2611-0035') === '138/140');
  const lg11 = x.new.find(s => s.unit === 'LG-11');
  t('LG-11 shift voucher stays without a number', !!lg11 && lg11.payments.filter(p => p.notes.includes('JV-000038')).every(p => p.r_no === null));
  t('no existing number overwritten', x.overwritten === 0);
  for (const k of Object.keys(x.h0)) t('back-fill + refresh left unchanged: ' + k, x.h0[k] === x.h1[k]);
  t('anon/authenticated cannot call the internals', Object.values(x.acl).every(v => v === false), JSON.stringify(x.acl));
  const strip = a => JSON.stringify(a.map(s => ({ ...s, payments: (s.payments || []).map(p => ({ ...p, r_no: null })) })));
  t('sales made', x.new.length > 0 && x.new.every(s => s.ok === 'true' && s.payments), x.new.filter(s => s.ok !== 'true').map(s => s.saf + ' ' + s.err).join('; ') || x.new.length + ' test sales');
  t('old code gives no number', x.old.every(s => (s.payments || []).every(p => p.r_no === null)));
  t('old and new sales identical except the number', strip(x.old) === strip(x.new));
  x.new.forEach(s => console.log('  ' + s.saf, s.unit, (s.payments || []).map(p => p.notes.split(',')[0].replace('NexuFinance ', '') + ' ' + p.amount + ' R#' + (p.r_no || '-')).join(' | ')));
  console.log('Draft token_no:', JSON.stringify(x.draft_tokens, null, 1));
  const live = await q(`select (select count(*) from pg_proc where proname = '_nf_receipt_no') helper_live, (select count(*) from payments where manual_number is null and notes ~ '^NexuFinance \\S+, received before the sale') empty_rows, (select count(*) from clients where cnic like '99999-00000%') dry_clients`);
  console.log('after rollback:', JSON.stringify(live)); console.log(bad ? bad + ' FAILED' : 'ALL PASS'); process.exit(bad ? 1 : 0);
})();
