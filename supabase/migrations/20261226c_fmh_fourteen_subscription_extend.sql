-- APPLIED 2026-12-26 as version 20261226115427 (Rashid: "yes")
-- 20261226c: FMH's and Fourteen Group of companies' RMS subscriptions extended by one month (Rashid,
-- 26-Dec-2026: "FMH aur Fourteen ki subscription bhi ek mahina extend karo").
-- Both periods ended 25-Dec-2026 23:59:59 PKT and the expiry job set them to pending_payment. Each runs again
-- from 26-Dec-2026 00:00 PKT to 25-Jan-2027 23:59:59 PKT. Only these two rows, and only while they are still
-- pending_payment; invoices and pay links are left as they are.
DO $$
DECLARE v_n int;
BEGIN
  PERFORM public._rms_actor('Rashid', 'owner');
  PERFORM set_config('rms.audit_reason', 'FMH and Fourteen Group subscriptions extended one month (Rashid, 26-Dec-2026)', true);
  UPDATE public.subscriptions
     SET status = 'active',
         current_period_start = '2026-12-25 19:00:00+00',
         current_period_end   = '2027-01-25 18:59:59+00',
         updated_at = now()
   WHERE (id, company_id) IN (('4bd7ce7a-edeb-450a-adde-cfca0bee48f9'::uuid, '71d33e07-e55c-49af-8f5b-fdd7fd6e8612'::uuid),
                              ('c36481c3-e62c-41c5-894b-f9e3b067baa0'::uuid, '3249e3b5-c411-4f5f-ae48-0246304c9c87'::uuid))
     AND status = 'pending_payment';
  GET DIAGNOSTICS v_n = ROW_COUNT;
  IF v_n <> 2 THEN RAISE EXCEPTION 'expected 2 subscriptions, found %', v_n; END IF;
END $$;
