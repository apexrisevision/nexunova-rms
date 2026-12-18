-- APPLIED 2026-12-18 as version 20261218095624 (Rashid: "yes").
-- 20261218e: a V.Hold releases itself when its time is up, and the trail says "System Auto Released"
-- (Rashid, 18-Dec-2026). Awami holds otherwise wait in the Directors' Room for Release or Extend
-- (projects.holds_need_decision); a V.Hold no longer waits, under three conditions he set:
--   * only holds made from now on: reservations.auto_release_ok is false on every existing row and true on new
--     ones, so the 60 V.Holds already overdue today stay in the Directors' Room as they are;
--   * the unit is still on a status marked auto_release (Awami: V.Hold) when the time runs out - a hold moved to
--     Reserve, Pagri, Sold or a sale is not touched;
--   * no token on it (token_received / token_amount), no pending sale submission, no Sale Approval Form in progress
--     on the unit - those wait for a decision as before.
-- The sweep runs every 5 minutes instead of hourly, so a 24-hour hold is released within 5 minutes of its end.
-- Nothing else in the sweep changes: other tenants and Reserved holds behave exactly as before.

ALTER TABLE public.category_unit_statuses ADD COLUMN IF NOT EXISTS auto_release boolean NOT NULL DEFAULT false;
COMMENT ON COLUMN public.category_unit_statuses.auto_release IS
  'A hold on this status is released by the expiry sweep when its time is up, even where holds need a director''s decision (20261218e).';
UPDATE public.category_unit_statuses SET auto_release = true
 WHERE project_id = '59ded55b-9bc2-45b2-a372-49fc31807fa9' AND id = '2409141f-c90b-45c0-ae48-a6338d115fe6' AND status_name = 'V.Hold';

-- existing holds: false (they keep waiting for a decision); holds made from now on: true
ALTER TABLE public.reservations ADD COLUMN IF NOT EXISTS auto_release_ok boolean NOT NULL DEFAULT false;
ALTER TABLE public.reservations ALTER COLUMN auto_release_ok SET DEFAULT true;
COMMENT ON COLUMN public.reservations.auto_release_ok IS
  'Made after 20261218e: may be released by the sweep when its status is auto_release. False on holds made before.';

CREATE OR REPLACE FUNCTION public.cron_expire_reservations()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v_res public.reservations%ROWTYPE; v_avail uuid; v_count int := 0; v_auto int := 0; v_is_auto boolean;
BEGIN
  FOR v_res IN
    SELECT * FROM public.reservations r
    WHERE r.status='active' AND r.expiry_date < now()
      /* a project whose directors decide is left alone: its overdue holds
         wait in the Directors' Room for Release or Extend - except a hold the
         tenant lets go by itself (20261218e: Awami V.Hold, no token, made
         after the rule came in) */
      AND (NOT EXISTS (SELECT 1 FROM public.units hu
                         JOIN public.projects hp ON hp.id = hu.project_id
                        WHERE hu.id = r.unit_id AND hp.holds_need_decision)
           OR public._hold_auto_release(r.id))
      AND NOT EXISTS (SELECT 1 FROM public.sale_submissions s
                      WHERE s.reservation_id=r.id AND s.status='pending')
  LOOP
    v_is_auto := public._hold_auto_release(v_res.id);
    IF v_is_auto THEN
      PERFORM public._rms_actor('System Auto Released', 'sweep');
      PERFORM set_config('rms.audit_reason', 'V.Hold time over - released automatically', true);
    ELSE
      PERFORM public._rms_actor('System — expiry sweep', 'sweep');  -- 20261004a: who did it, for the unit trail
      PERFORM set_config('rms.audit_reason', '', true);
    END IF;
    UPDATE public.reservations SET status='expired', updated_at=now() WHERE id=v_res.id;
    SELECT id INTO v_avail FROM public.category_unit_statuses
     WHERE company_id=v_res.company_id AND project_id=v_res.project_id AND is_available AND is_active
     ORDER BY sort_order LIMIT 1;
    IF v_avail IS NOT NULL THEN
      UPDATE public.units SET status_id=v_avail, updated_at=now()
       WHERE id=v_res.unit_id AND company_id=v_res.company_id
         /* ONLY A UNIT STILL ON A TEMPORARY TAG IS PUT BACK ON THE SHELF.
            FF-89 and GF-176 were booked V.Hold, re-tagged Pagri, and this
            sweep opened them anyway because the hold still carried the V.Hold
            expiry. A unit now on Pagri, Landowner, Sold or any sale status is
            left exactly where it is; only the lapsed hold row is closed. */
         AND EXISTS (SELECT 1 FROM public.category_unit_statuses ks
                      WHERE ks.id = units.status_id AND ks.nature = 'temporary');
    END IF;
    v_count := v_count + 1;
    IF v_is_auto THEN v_auto := v_auto + 1; END IF;
  END LOOP;
  RETURN jsonb_build_object('success',true,'expired_count',v_count,'auto_released',v_auto,'ran_at',now());
END; $function$;

-- may this hold go by itself? (20261218e)
CREATE OR REPLACE FUNCTION public._hold_auto_release(p_res uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  SELECT EXISTS (
    SELECT 1 FROM public.reservations r
      JOIN public.units u ON u.id = r.unit_id
      JOIN public.category_unit_statuses cs ON cs.id = u.status_id
     WHERE r.id = p_res AND r.auto_release_ok AND cs.auto_release
       AND NOT COALESCE(r.token_received, false) AND COALESCE(r.token_amount, 0) = 0
       AND NOT EXISTS (SELECT 1 FROM public.sale_approval_forms f
                        WHERE f.unit_id = r.unit_id AND f.status IN ('draft','submitted','verified')));
$function$;
REVOKE ALL ON FUNCTION public._hold_auto_release(uuid) FROM PUBLIC, anon, authenticated;

-- every 5 minutes instead of hourly at :13
SELECT cron.alter_job(job_id := (SELECT jobid FROM cron.job WHERE jobname = 'expire-reservations'), schedule := '*/5 * * * *');
