-- 20261218d: Awami Market launching rates per the price-plan brochure: +10% on every Available (unsold) unit,
-- each floor's zones kept (LG 65,000->71,500; GF 60,000->66,000; FF 35,000->38,500, 40,000->44,000;
-- SF 20,000->22,000, 25,000->27,500, 30,000->33,000; 3rd 16,000->17,600; 4th 15,000->16,500; 5th 11,000->12,100).
-- 793 units, value 6,45,94,97,020 -> 7,10,54,46,722. Sold, Sold-Entry Pending, Pagri, V.Hold, Reserved, Landowner
-- and Dead units untouched. Requested by Syed Yousaf Shah, approved by Rashid Manzoor (CFO) in chat, 18-Dec-2026.
-- Applied once on 18-Dec-2026 (SQL editor). Trail: project_price_revisions (10 rows, one batch_id),
-- availability_price_updates (10 rows), unit_price_changes (793 rows). Guarded: a re-run does nothing.
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM public.project_price_revisions
              WHERE project_id = '59ded55b-9bc2-45b2-a372-49fc31807fa9'
                AND requested_by = 'Syed Yousaf Shah' AND effective_date = '2026-12-18') THEN
    RAISE NOTICE '20261218d already applied - nothing to do';
    RETURN;
  END IF;
  PERFORM set_config('app.awami_price_approved_by', 'Rashid', true),
          set_config('app.awami_price_reason', 'Launching rates per brochure: +10% on all Available (unsold) units; requested by Syed Yousaf Shah, approved by Rashid (18-Dec-2026)', true);
  CREATE TEMP TABLE _pr ON COMMIT DROP AS
  SELECT u.id, u.floor_label, u.base_price AS was, round(u.base_price / nullif(u.area, 0)) AS old_rate,
         round(round(u.base_price / nullif(u.area, 0)) * 1.1) AS new_rate, round(u.base_price * 1.1) AS now_is
    FROM public.units u JOIN public.category_unit_statuses cs ON cs.id = u.status_id
   WHERE u.project_id = '59ded55b-9bc2-45b2-a372-49fc31807fa9' AND cs.is_available AND u.area > 0;
  INSERT INTO public.project_price_revisions (company_id, project_id, old_price, new_price, effective_date, reason, revised_by,
         units_updated, floor_label, all_statuses, units_skipped, value_before, value_after, per_sqft, requested_by, approved_by, batch_id)
  SELECT '96d210e7-e63b-4ef0-b1d0-74e622eac7ce', '59ded55b-9bc2-45b2-a372-49fc31807fa9', old_rate, new_rate, '2026-12-18',
         'Launching rates per brochure (+10%). Only Available units; sold, pagri, holds and reserved units unchanged.', 'Rashid',
         count(*), floor_label, false, 0, sum(was), sum(now_is), true, 'Syed Yousaf Shah', 'Rashid', b.bid
    FROM _pr, (SELECT gen_random_uuid() AS bid) b GROUP BY floor_label, old_rate, new_rate, b.bid;
  INSERT INTO public.availability_price_updates (company_id, project_id, floor_label, rate, area_unit, units_changed, units_skipped, value_before, value_after, sample)
  SELECT '96d210e7-e63b-4ef0-b1d0-74e622eac7ce', '59ded55b-9bc2-45b2-a372-49fc31807fa9', floor_label, new_rate, 'sqft', count(*), 0, sum(was), sum(now_is),
         jsonb_build_object('old_rate', old_rate, 'pct', 10, 'requested_by', 'Syed Yousaf Shah', 'approved_by', 'Rashid', 'note', 'Launching rates per brochure')
    FROM _pr GROUP BY floor_label, old_rate, new_rate;
  UPDATE public.units u SET base_price = p.now_is, updated_at = now() FROM _pr p WHERE u.id = p.id;
END $$;
