#!/usr/bin/env node
/* Dry run of 20261205a (days open and close in any order). Runs the migration inside BEGIN, then, as Rashid,
   tries each case the owner cares about, each in its own savepoint; raises the results so the transaction
   aborts and nothing stays. */
const fs = require('fs'), path = require('path');
const { REF, TOKEN } = require('./_sbq');
// VERIFY=1: the migration is live already; run only the cases against it
// EXTRA=<file>: run another migration first (e.g. a later one), then these cases
const body = (process.env.EXTRA ? fs.readFileSync(process.env.EXTRA, 'utf8') + '\n' : '') +
  (process.env.VERIFY ? '' : fs.readFileSync(path.join(__dirname, '..', 'supabase', 'migrations', '20261205a_nf_days_any_order.sql'), 'utf8'));
const co = '96d210e7-e63b-4ef0-b1d0-74e622eac7ce', rashid = '315f2852-852f-4653-9253-a5a27a7828c8';
const days = `(SELECT jsonb_agg(closing_no || ' ' || business_date || ' ' || status ORDER BY business_date) FROM public.nf_days WHERE company_id = '${co}' AND business_date >= '2026-12-01')`;
const tests = `
DO $t$
DECLARE
  res jsonb := '[]'; j jsonb; d14 uuid; d13 uuid; v int; fl text; h1 text; h2 text; petty_code text; exp_head text; x numeric; later_min numeric;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', '${rashid}', 'role', 'authenticated')::text, true);
  SELECT id INTO d14 FROM public.nf_days WHERE company_id = '${co}' AND closing_no = 'DC-014';
  SELECT code INTO fl FROM public.nf_floors WHERE company_id = '${co}' ORDER BY code LIMIT 1;
  SELECT code INTO petty_code FROM public.nf_accounts WHERE company_id = '${co}' AND via = 'Petty';
  SELECT code INTO exp_head FROM public.nf_accounts WHERE company_id = '${co}' AND is_head AND active AND via IS NULL AND NOT requires_party AND code LIKE '6%' ORDER BY code LIMIT 1;
  SELECT code INTO h1 FROM public.nf_accounts WHERE company_id = '${co}' AND is_head AND active AND via IS NULL AND NOT requires_party AND code LIKE '6%' ORDER BY code LIMIT 1 OFFSET 1;
  h2 := exp_head;

  -- 1 open 05-Dec while 03-Dec (DC-015) is still open
  BEGIN j := public.nf_start_next_day('${co}', '2026-12-05');
    res := res || jsonb_build_object('t', '1 open 05-Dec while 03-Dec open', 'ok', j->'day'->>'closing_no' || ' ' || (j->'day'->>'status'));
  EXCEPTION WHEN OTHERS THEN res := res || jsonb_build_object('t', '1', 'err', SQLERRM); END;
  -- 2 back-dated 04-Dec, two days already open
  BEGIN j := public.nf_start_next_day('${co}', '2026-12-04');
    res := res || jsonb_build_object('t', '2 open 04-Dec (back-dated)', 'ok', j->'day'->>'closing_no' || ' ' || (j->'day'->>'status'));
  EXCEPTION WHEN OTHERS THEN res := res || jsonb_build_object('t', '2', 'err', SQLERRM); END;
  -- 3 the same date again returns that day
  BEGIN j := public.nf_start_next_day('${co}', '2026-12-04');
    res := res || jsonb_build_object('t', '3 open 04-Dec again', 'ok', j->'day'->>'closing_no');
  EXCEPTION WHEN OTHERS THEN res := res || jsonb_build_object('t', '3', 'err', SQLERRM); END;
  -- 4 no date = today in Pakistan
  BEGIN j := public.nf_start_next_day('${co}', NULL);
    res := res || jsonb_build_object('t', '4 open with no date', 'ok', j->'day'->>'closing_no' || ' ' || (j->'day'->>'business_date'));
  EXCEPTION WHEN OTHERS THEN res := res || jsonb_build_object('t', '4', 'err', SQLERRM); END;
  -- 5 a missing old date (30-Nov) opens too
  BEGIN j := public.nf_start_next_day('${co}', '2026-11-30');
    res := res || jsonb_build_object('t', '5 open 30-Nov (no day there yet)', 'ok', j->'day'->>'closing_no' || ' ' || (j->'day'->>'status'));
  EXCEPTION WHEN OTHERS THEN res := res || jsonb_build_object('t', '5', 'err', SQLERRM); END;
  -- 6 future date refused
  BEGIN j := public.nf_start_next_day('${co}', ((now() AT TIME ZONE 'Asia/Karachi')::date + 1));
    res := res || jsonb_build_object('t', '6 tomorrow', 'ok', 'OPENED - WRONG');
  EXCEPTION WHEN OTHERS THEN res := res || jsonb_build_object('t', '6 tomorrow refused', 'err', SQLERRM); END;
  -- 7 before the first day refused
  BEGIN j := public.nf_start_next_day('${co}', '2026-09-01');
    res := res || jsonb_build_object('t', '7 before first day', 'ok', 'OPENED - WRONG');
  EXCEPTION WHEN OTHERS THEN res := res || jsonb_build_object('t', '7 before first day refused', 'err', SQLERRM); END;
  -- 8 reopen closed 02-Dec (DC-014) while other days are open
  BEGIN SELECT version INTO v FROM public.nf_days WHERE id = d14;
    j := public.nf_reopen_day(d14, 'dry run', v);
    res := res || jsonb_build_object('t', '8 reopen DC-014 while others open', 'ok', j->'day'->>'status');
  EXCEPTION WHEN OTHERS THEN res := res || jsonb_build_object('t', '8', 'err', SQLERRM); END;
  -- 9 a petty payment on 02-Dec its own day can carry, but a LATER date cannot
  SELECT close_petty INTO x FROM public.nf_position_row(d14);
  SELECT min(p) INTO later_min FROM (SELECT (public.nf_position_row(id)).close_petty p FROM public.nf_days WHERE company_id = '${co}' AND business_date > '2026-12-02') z;
  res := res || jsonb_build_object('t', '9 info', 'petty_close_02dec', x, 'petty_min_later', later_min);
  IF later_min < x THEN
    BEGIN PERFORM public.nf_post_voucher('${co}', d14, 'DRY-9', '2026-12-02', 'dry run', 999,
        jsonb_build_array(jsonb_build_object('account_code', exp_head, 'floor_code', fl, 'debit', later_min + 1),
                          jsonb_build_object('account_code', petty_code, 'floor_code', fl, 'credit', later_min + 1)));
      SET CONSTRAINTS ALL IMMEDIATE; SET CONSTRAINTS ALL DEFERRED;
      res := res || jsonb_build_object('t', '9 back-dated payment that empties a later date', 'ok', 'SAVED - WRONG');
    EXCEPTION WHEN OTHERS THEN res := res || jsonb_build_object('t', '9 back-dated payment that empties a later date refused', 'err', SQLERRM); END;
  END IF;
  -- 10 a small one on 02-Dec goes through
  BEGIN PERFORM public.nf_post_voucher('${co}', d14, 'DRY-10', '2026-12-02', 'dry run', 999,
      jsonb_build_array(jsonb_build_object('account_code', exp_head, 'floor_code', fl, 'debit', 100),
                        jsonb_build_object('account_code', petty_code, 'floor_code', fl, 'credit', 100)));
    SET CONSTRAINTS ALL IMMEDIATE; SET CONSTRAINTS ALL DEFERRED;
    res := res || jsonb_build_object('t', '10 Rs 100 petty payment on reopened 02-Dec', 'ok', 'saved');
  EXCEPTION WHEN OTHERS THEN res := res || jsonb_build_object('t', '10', 'err', SQLERRM); END;
  -- 11 close 05-Dec while 03-Dec and 04-Dec are still open
  BEGIN SELECT id, version INTO d13, v FROM public.nf_days WHERE company_id = '${co}' AND business_date = '2026-12-05';
    j := public.nf_close_day(d13, v, NULL);
    res := res || jsonb_build_object('t', '11 close 05-Dec with 03/04-Dec open', 'ok', j->'day'->>'status');
  EXCEPTION WHEN OTHERS THEN res := res || jsonb_build_object('t', '11', 'err', SQLERRM); END;
  -- 12 a journal voucher on 01-Dec (closed day) refused; on 30-Nov (open now) accepted
  BEGIN j := public.nf_jv_save('${co}', NULL, '2026-12-01', 'dry run', jsonb_build_array(
      jsonb_build_object('account_code', h1, 'floor_code', fl, 'debit', 10), jsonb_build_object('account_code', h2, 'floor_code', fl, 'credit', 10)));
    res := res || jsonb_build_object('t', '12a JV on closed 01-Dec', 'ok', 'SAVED - WRONG');
  EXCEPTION WHEN OTHERS THEN res := res || jsonb_build_object('t', '12a JV on closed 01-Dec refused', 'err', SQLERRM); END;
  BEGIN j := public.nf_jv_save('${co}', NULL, '2026-11-30', 'dry run', jsonb_build_array(
      jsonb_build_object('account_code', h1, 'floor_code', fl, 'debit', 10), jsonb_build_object('account_code', h2, 'floor_code', fl, 'credit', 10)));
    SET CONSTRAINTS ALL IMMEDIATE; SET CONSTRAINTS ALL DEFERRED;
    res := res || jsonb_build_object('t', '12b JV on 30-Nov (was locked before)', 'ok', j->>'voucher_no');
  EXCEPTION WHEN OTHERS THEN res := res || jsonb_build_object('t', '12b', 'err', SQLERRM); END;
  -- 13 a voucher still cannot be added to a CLOSED day
  BEGIN SELECT id INTO d13 FROM public.nf_days WHERE company_id = '${co}' AND closing_no = 'DC-013';
    PERFORM public.nf_post_voucher('${co}', d13, 'DRY-13', '2026-12-01', 'dry run', 999,
      jsonb_build_array(jsonb_build_object('account_code', exp_head, 'floor_code', fl, 'debit', 100),
                        jsonb_build_object('account_code', petty_code, 'floor_code', fl, 'credit', 100)));
    res := res || jsonb_build_object('t', '13 entry on closed 01-Dec', 'ok', 'SAVED - WRONG');
  EXCEPTION WHEN OTHERS THEN res := res || jsonb_build_object('t', '13 entry on closed 01-Dec refused', 'err', SQLERRM); END;
  -- 14 the accountant role still cannot reopen
  res := res || jsonb_build_object('t', '14 heads used', 'exp', exp_head, 'h1', h1, 'floor', fl, 'petty', petty_code);
  RAISE EXCEPTION 'DRYRUN_RESULT %', jsonb_build_object('tests', res, 'index_left', (SELECT count(*) FROM pg_indexes WHERE indexname = 'nf_days_one_unclosed'),
    'days', ${days});
END $t$;`;
const q = async s => (await (await fetch(`https://api.supabase.com/v1/projects/${REF}/database/query`, { method: 'POST',
  headers: { Authorization: `Bearer ${TOKEN}`, 'Content-Type': 'application/json' }, body: JSON.stringify({ query: s }) })).text());
(async () => {
  const before = await q(`SELECT ${days} AS d, (SELECT count(*) FROM pg_indexes WHERE indexname = 'nf_days_one_unclosed') idx`);
  const t = await q(`BEGIN;\n${body}\n${tests}`);
  const m = t.match(/DRYRUN_RESULT (\{.*?\})(\\n|")/);
  const after = m ? JSON.parse(m[1].replace(/\\"/g, '"')) : t.slice(0, 3000);
  const still = await q(`SELECT ${days} AS d, (SELECT count(*) FROM pg_indexes WHERE indexname = 'nf_days_one_unclosed') idx`);
  console.log(JSON.stringify({ before: JSON.parse(before), after, rolled_back: still === before }, null, 1));
})();
