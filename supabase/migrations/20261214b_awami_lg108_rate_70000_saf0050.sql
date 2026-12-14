-- 20261214b: Awami Market LG-108 rate 75,000 -> 70,000 per sqft (171.19 sqft): base price 1,28,39,250 -> 1,19,83,300,
-- and SAF-0050 (draft, LG-108, prepared by Naseer) takes it with the SAME net price 1,09,56,160 (about 64,000 per sqft):
-- the discount drops 18,83,090 -> 10,27,140. Requested and approved by Rashid Manzoor (CFO) in chat, 14-Dec-2026
-- ("net wahi rahe"). The unit goes through the Awami price lock, which writes unit_price_changes. The form is
-- recomputed with the unit block and _saf_compute exactly as saf_submit does; buyer, agent, plan, dates and the
-- discount reason are not touched; it stays a draft. Guards on the old figures make a re-run do nothing.
SELECT set_config('app.awami_price_approved_by', 'Rashid', true),
       set_config('app.awami_price_reason', '14-Dec-2026 Rashid approved in chat: LG-108 rate 75,000 -> 70,000 per sqft (171.19 sqft), SAF-0050 net price unchanged', true);
UPDATE public.units SET base_price = round(area * 70000)
 WHERE id = '78b47bbb-3488-41e0-8711-fa7c08c5e907' AND unit_no = 'LG-108'
   AND project_id = '59ded55b-9bc2-45b2-a372-49fc31807fa9' AND base_price = 12839250;

WITH f AS (SELECT s.id, public._saf_compute(to_jsonb(s) || public._saf_unit_block(s.unit_id)
                    || jsonb_build_object('discount_amount', 11983300 - 10956160)) AS v
             FROM public.sale_approval_forms s
            WHERE s.saf_no = 'SAF-0050' AND s.status = 'draft' AND s.unit_id = '78b47bbb-3488-41e0-8711-fa7c08c5e907'
              AND s.base_price = 12839250 AND s.net_price = 10956160)
UPDATE public.sale_approval_forms s SET
  rate_per_sqft = (f.v->>'rate_per_sqft')::numeric, area_sqft = (f.v->>'area_sqft')::numeric,
  base_price = (f.v->>'base_price')::numeric, net_price = (f.v->>'net_price')::numeric,
  discount_amount = (f.v->>'discount_amount')::numeric, discount_pct = (f.v->>'discount_pct')::numeric,
  discount_beyond_standard = (f.v->>'discount_beyond_standard')::boolean,
  dp_pct = (f.v->>'dp_pct')::numeric, dp_amount = (f.v->>'dp_amount')::numeric,
  installment_count = (f.v->>'installment_count')::int, installment_amount = (f.v->>'installment_amount')::numeric,
  schedule_json = f.v->'schedule_json', dp_balance = (f.v->>'dp_balance')::numeric,
  commission_amount = (f.v->>'commission_amount')::numeric, updated_at = now()
FROM f WHERE s.id = f.id AND (f.v->>'net_price')::numeric = 10956160;
