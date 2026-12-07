-- 20261207c: SAF-0042 (draft, Awami GF-44, prepared by Naseer) takes GF-44's new price (20261207b: rate 65,000, base 1,71,49,600).
-- Requested and approved by Rashid Manzoor (CFO) in chat, 07-Dec-2026. Guard on the old price: a re-run does nothing.
-- SAF-0042 (draft, GF-44) takes the unit's new price: the unit block and _saf_compute, exactly as saf_submit would;
-- everything else on the form (buyer, nominee, agent, plan, sale date) unchanged; stays a draft.
WITH f AS (SELECT s.id, public._saf_compute(to_jsonb(s) || public._saf_unit_block(s.unit_id)) AS v
             FROM public.sale_approval_forms s
            WHERE s.saf_no = 'SAF-0042' AND s.status = 'draft' AND s.unit_id = 'aca9e471-3fec-4aac-be64-9dd6144311d4'
              AND s.base_price = 21107200)
UPDATE public.sale_approval_forms s SET
  rate_per_sqft = (f.v->>'rate_per_sqft')::numeric, area_sqft = (f.v->>'area_sqft')::numeric,
  base_price = (f.v->>'base_price')::numeric, net_price = (f.v->>'net_price')::numeric,
  discount_amount = (f.v->>'discount_amount')::numeric, discount_pct = (f.v->>'discount_pct')::numeric,
  discount_beyond_standard = (f.v->>'discount_beyond_standard')::boolean,
  dp_pct = (f.v->>'dp_pct')::numeric, dp_amount = (f.v->>'dp_amount')::numeric,
  installment_count = (f.v->>'installment_count')::int, installment_amount = (f.v->>'installment_amount')::numeric,
  schedule_json = f.v->'schedule_json', dp_balance = (f.v->>'dp_balance')::numeric,
  commission_amount = (f.v->>'commission_amount')::numeric, updated_at = now()
FROM f WHERE s.id = f.id;
