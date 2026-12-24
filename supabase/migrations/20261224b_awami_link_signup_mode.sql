-- APPLIED 2026-12-24 as version 20261224070556 (Rashid: "yes")
-- 20261224b: Awami Market link -> 'signup' mode (Rashid, 24-Dec-2026: "signup mode on kar do").
-- The link stays open as today; the page offers sign-up / sign-in ahead of 'required'.
-- Only the Awami link (d8dc6234...). KBH, FMH and every other link stay 'off'.
UPDATE public.availability_links SET login_mode = 'signup'
 WHERE id = 'd8dc6234-8bff-45aa-a242-841d3bb983b9' AND login_mode = 'off' AND NOT revoked;
