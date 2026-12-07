-- 20261207b: Awami Market GF-44 rate 80,000 -> 65,000 per sqft (263.84 sqft): base price 2,11,07,200 -> 1,71,49,600.
-- Requested and approved by Rashid Manzoor (CFO) in chat, 07-Dec-2026. Goes through the Awami price lock, which
-- writes the change to unit_price_changes. Only this unit; the guard on the old price makes a re-run do nothing.
SELECT set_config('app.awami_price_approved_by', 'Rashid', true),
       set_config('app.awami_price_reason', '07-Dec-2026 Rashid approved in chat: GF-44 rate 80,000 -> 65,000 per sqft (263.84 sqft)', true);
UPDATE public.units SET base_price = round(area * 65000)
 WHERE id = 'aca9e471-3fec-4aac-be64-9dd6144311d4' AND unit_no = 'GF-44'
   AND project_id = '59ded55b-9bc2-45b2-a372-49fc31807fa9' AND base_price = 21107200;
