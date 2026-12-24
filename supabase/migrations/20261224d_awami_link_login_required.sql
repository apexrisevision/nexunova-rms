-- APPLIED 2026-12-24 as version 20261224073659 (Rashid: "yes")
-- 20261224d: Awami Market link -> 'required' (Rashid, 24-Dec-2026: "koi b approach na kar sakay
-- yahan tak without signin"). Nothing of the building, the Directors' Room, the Recovery List,
-- the SAF room or link payments answers without an approved login. Sign-up and login still work.
-- Only the Awami link (d8dc6234...). KBH, FMH and every other link stay 'off'.
UPDATE public.availability_links SET login_mode = 'required'
 WHERE id = 'd8dc6234-8bff-45aa-a242-841d3bb983b9' AND login_mode = 'signup' AND NOT revoked;
