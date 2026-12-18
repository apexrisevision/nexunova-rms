-- APPLIED 2026-12-18 as version 20261218061358 (Rashid: "yes").
-- 20261218b: Reserve and Sold back on the reservation link, as they were before 20261218a (Rashid, 18-Dec-2026:
-- "sirf V.Hold se baqi dino k option hatao sirf 24 hours kar do. aur baqi sold, pagri, reserve as it is rehne do").
-- 20261218a also took them off the link; that was not asked for. V.Hold stays at 24 hours (link_days = 1).
-- Pagri was not on the link before (public_choice false since 2026-10-09) and is not touched.

UPDATE public.category_unit_statuses SET public_choice = true
 WHERE project_id = '59ded55b-9bc2-45b2-a372-49fc31807fa9'
   AND id IN ('b15fdc01-0ab9-495a-ae0a-157eeba8543e', '14ad40c0-70e5-4833-803f-2e0caac0c2d0')   -- Reserved, Sold - Entry Pending
   AND NOT public_choice;
