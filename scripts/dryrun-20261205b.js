#!/usr/bin/env node
/* Dry run of 20261205b (no cash / petty / bank entry on a day while a LATER day is CLOSED or SUBMITTED). Runs the
   migration inside BEGIN, then, as Rashid, through the same RPCs the screen calls, each case in its own savepoint;
   raises the results so the transaction aborts and nothing stays. VERIFY=1: the migration is live, run only the cases. */
const fs = require('fs'), path = require('path');
const { REF, TOKEN } = require('./_sbq');
const body = process.env.VERIFY ? '' : fs.readFileSync(path.join(__dirname, '..', 'supabase', 'migrations', '20261205b_nf_later_day_closed_guard.sql'), 'utf8');
const co = '96d210e7-e63b-4ef0-b1d0-74e622eac7ce', rashid = '315f2852-852f-4653-9253-a5a27a7828c8';
const state = `(SELECT jsonb_build_object(
  'days', (SELECT jsonb_agg(closing_no || ' ' || business_date || ' ' || status ORDER BY business_date) FROM public.nf_days WHERE company_id = '${co}' AND business_date >= '2026-12-01'),
  'vouchers', (SELECT count(*) FROM public.nf_vouchers WHERE company_id = '${co}'),
  'legs', (SELECT jsonb_build_object('n', count(*), 'dr', sum(debit), 'cr', sum(credit)) FROM public.nf_voucher_legs WHERE company_id = '${co}')))`;
const tests = `
DO $t$
DECLARE
  res jsonb := '[]'; j jsonb; d3 uuid; d4 uuid; v int; line uuid; vid uuid; snap numeric; live numeric; old_snap numeric;
  fl text := '4F'; petty text := 'Petty';
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', '${rashid}', 'role', 'authenticated')::text, true);
  SELECT id INTO d3 FROM public.nf_days WHERE company_id = '${co}' AND business_date = '2026-12-03';

  -- d) no later day at all: a petty payment on 03-Dec saves as before
  BEGIN j := public.nf_save_line(d3, NULL, 'OUT', NULL, 'DRYRUN-5B petty one', '60100', fl, petty, 100, NULL, NULL);
    SELECT l.id, l.voucher_id INTO line, vid FROM public.nf_voucher_legs l JOIN public.nf_vouchers x ON x.id = l.voucher_id
     WHERE x.day_id = d3 AND x.narration = 'DRYRUN-5B petty one' AND l.line_no = 1;
    res := res || jsonb_build_object('t', 'd  no later closed day: petty 100 on 03-Dec', 'ok', 'saved');
  EXCEPTION WHEN OTHERS THEN res := res || jsonb_build_object('t', 'd', 'err', SQLERRM); END;

  -- set up: open 04-Dec and close it (nothing on it)
  j := public.nf_start_next_day('${co}', '2026-12-04');
  d4 := (j->'day'->>'id')::uuid;
  SELECT version INTO v FROM public.nf_days WHERE id = d4;
  j := public.nf_close_day(d4, v, NULL);
  SELECT close_petty INTO old_snap FROM public.nf_days WHERE id = d4;
  res := res || jsonb_build_object('t', 'setup 04-Dec', 'ok', j->'day'->>'closing_no' || ' ' || (j->'day'->>'status'), 'petty_snapshot', old_snap);

  -- a) a new petty payment on 03-Dec while 04-Dec is closed
  BEGIN j := public.nf_save_line(d3, NULL, 'OUT', NULL, 'DRYRUN-5B petty two', '60100', fl, petty, 100, NULL, NULL);
    res := res || jsonb_build_object('t', 'a  petty 100 on 03-Dec, 04-Dec CLOSED', 'ok', 'SAVED - WRONG');
  EXCEPTION WHEN OTHERS THEN DECLARE dt text; BEGIN GET STACKED DIAGNOSTICS dt = PG_EXCEPTION_DETAIL;
    res := res || jsonb_build_object('t', 'a  petty 100 on 03-Dec, 04-Dec CLOSED: refused', 'err', SQLERRM, 'detail', dt::jsonb); END; END;

  -- b1) edit only the head of the saved line (same amount, same box)
  BEGIN SELECT version INTO v FROM public.nf_vouchers WHERE id = vid;
    j := public.nf_save_line(d3, line, 'OUT', NULL, 'DRYRUN-5B petty one', '60200', fl, petty, 100, v, NULL);
    res := res || jsonb_build_object('t', 'b1 head-only edit (60100 -> 60200) on 03-Dec, 04-Dec CLOSED', 'ok', 'saved');
  EXCEPTION WHEN OTHERS THEN res := res || jsonb_build_object('t', 'b1', 'err', SQLERRM); END;
  -- b2) a journal voucher dated 03-Dec (no cash leg)
  BEGIN j := public.nf_jv_save('${co}', NULL, '2026-12-03', 'DRYRUN-5B jv', jsonb_build_array(
      jsonb_build_object('account_code', '60200', 'floor_code', fl, 'debit', 10), jsonb_build_object('account_code', '60100', 'floor_code', fl, 'credit', 10)));
    SET CONSTRAINTS ALL IMMEDIATE; SET CONSTRAINTS ALL DEFERRED;
    res := res || jsonb_build_object('t', 'b2 JV (no cash leg) dated 03-Dec, 04-Dec CLOSED', 'ok', j->>'voucher_no');
  EXCEPTION WHEN OTHERS THEN res := res || jsonb_build_object('t', 'b2', 'err', SQLERRM); END;
  -- b3) change the amount of the saved line
  BEGIN SELECT version INTO v FROM public.nf_vouchers WHERE id = vid;
    j := public.nf_save_line(d3, line, 'OUT', NULL, 'DRYRUN-5B petty one', '60200', fl, petty, 150, v, NULL);
    res := res || jsonb_build_object('t', 'b3 amount 100 -> 150', 'ok', 'SAVED - WRONG');
  EXCEPTION WHEN OTHERS THEN res := res || jsonb_build_object('t', 'b3 amount 100 -> 150 on 03-Dec, 04-Dec CLOSED: refused', 'err', SQLERRM); END;
  -- b4) delete the saved line
  BEGIN SELECT version INTO v FROM public.nf_vouchers WHERE id = vid;
    j := public.nf_delete_line(line, v);
    res := res || jsonb_build_object('t', 'b4 delete', 'ok', 'DELETED - WRONG');
  EXCEPTION WHEN OTHERS THEN res := res || jsonb_build_object('t', 'b4 delete the petty line on 03-Dec, 04-Dec CLOSED: refused', 'err', SQLERRM); END;

  -- c) reopen 04-Dec: the 03-Dec payment goes through; close 04-Dec again: its snapshot is the new position
  SELECT version INTO v FROM public.nf_days WHERE id = d4;
  j := public.nf_reopen_day(d4, 'dry run', v);
  BEGIN j := public.nf_save_line(d3, NULL, 'OUT', NULL, 'DRYRUN-5B petty two', '60100', fl, petty, 100, NULL, NULL);
    res := res || jsonb_build_object('t', 'c1 04-Dec reopened: petty 100 on 03-Dec', 'ok', 'saved');
  EXCEPTION WHEN OTHERS THEN res := res || jsonb_build_object('t', 'c1', 'err', SQLERRM); END;
  SELECT version INTO v FROM public.nf_days WHERE id = d4;
  j := public.nf_close_day(d4, v, NULL);
  SELECT close_petty INTO snap FROM public.nf_days WHERE id = d4;
  SELECT close_petty INTO live FROM public.nf_position_row(d4);
  res := res || jsonb_build_object('t', 'c2 04-Dec closed again', 'old_snapshot', old_snap, 'new_snapshot', snap, 'live_position', live,
                                   'ok', CASE WHEN snap = live AND snap = old_snap - 100 THEN 'snapshot = live, 100 less than before' ELSE 'MISMATCH' END);

  -- e) SUBMITTED counts the same as CLOSED
  SELECT version INTO v FROM public.nf_days WHERE id = d4;
  j := public.nf_reopen_day(d4, 'dry run', v);
  SELECT version INTO v FROM public.nf_days WHERE id = d4;
  j := public.nf_submit_day(d4, v);
  BEGIN j := public.nf_save_line(d3, NULL, 'IN', NULL, 'DRYRUN-5B petty three', '60100', fl, petty, 100, NULL, NULL);
    res := res || jsonb_build_object('t', 'e  04-Dec SUBMITTED', 'ok', 'SAVED - WRONG');
  EXCEPTION WHEN OTHERS THEN res := res || jsonb_build_object('t', 'e  receipt on 03-Dec, 04-Dec SUBMITTED: refused', 'err', SQLERRM); END;

  RAISE EXCEPTION 'DRYRUN_RESULT %', jsonb_build_object('tests', res);
END $t$;`;
const q = async s => (await (await fetch(`https://api.supabase.com/v1/projects/${REF}/database/query`, { method: 'POST',
  headers: { Authorization: `Bearer ${TOKEN}`, 'Content-Type': 'application/json' }, body: JSON.stringify({ query: s }) })).text());
(async () => {
  const before = await q(`SELECT ${state} AS s`);
  const t = await q(`BEGIN;\n${body}\n${tests}`);
  const m = t.match(/DRYRUN_RESULT (\{.*?\})(\\n|")/);
  const after = m ? JSON.parse(m[1].replace(/\\"/g, '"')) : t.slice(0, 3000);
  const still = await q(`SELECT ${state} AS s`);
  console.log(JSON.stringify({ before: JSON.parse(before)[0].s, after, rolled_back: still === before }, null, 1));
})();
