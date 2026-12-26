-- APPLIED 2026-12-26 as version 20261226114942 (Rashid: "yes")
-- 20261226b: Awami Market's RMS subscription extended by one month (Rashid, 26-Dec-2026: "awami ki subscrtipion
-- stop hai, extend it for one month now").
-- The period ended 25-Dec-2026 23:59:59 PKT and the expiry job set it to pending_payment. It runs again from
-- 26-Dec-2026 00:00 PKT to 25-Jan-2027 23:59:59 PKT. Only this one row, and only while it is still
-- pending_payment; invoices and pay links are left as they are. FMH and Fourteen Group are not touched.
DO $$
DECLARE v_n int;
BEGIN
  PERFORM public._rms_actor('Rashid', 'owner');
  PERFORM set_config('rms.audit_reason', 'Awami Market subscription extended one month (Rashid, 26-Dec-2026)', true);
  UPDATE public.subscriptions
     SET status = 'active',
         current_period_start = '2026-12-25 19:00:00+00',
         current_period_end   = '2027-01-25 18:59:59+00',
         updated_at = now()
   WHERE id = 'f1c72f87-2621-4e5c-a3b2-70bbf46160e2'
     AND company_id = '96d210e7-e63b-4ef0-b1d0-74e622eac7ce'
     AND status = 'pending_payment';
  GET DIAGNOSTICS v_n = ROW_COUNT;
  IF v_n <> 1 THEN RAISE EXCEPTION 'expected 1 subscription, found %', v_n; END IF;
END $$;
