-- ══ Awami Market: Hafiz Shah Islam's units shifted (Waqar Landlord's bookings) (20261130a) ══
-- APPLIED 30-Nov-2026 as 20261130071106, on the owner's yes.
-- Owner Rashid approved 30-Nov-2026; asked by Waqar Landlord through Naseer Afridi.
--   A. GF-185 -> GF-178: sale SAL-2026-0025 (payments + installments follow sale_id) and its converted token
--      reservation (10,00,000, #173 + #182). GF-178's morning hold is given the buyer, then closed.
--   B. GF-120 + GF-121 -> GF-114: the GF-120 token reservation (15,00,000, #153/#163/#174, T.R) moves to GF-114;
--      GF-121 (no money) is merged, its draft SAF-0029 moves to GF-114. GF-114's morning V.Hold is cancelled.
--   C. GF-185, GF-120, GF-121 back to Available.
-- No price or area changes (all five units are 171.19 sq ft at 1,02,71,400). NexuFinance is not touched.
-- SAF-0028 (approved, locked, GF-185) is left as it is: a new SAF for GF-178 must be prepared and approved.
-- Every UPDATE is guarded by its expected old values and must hit exactly one row.

DO $m$
DECLARE
  u185 uuid := 'a799286b-af2a-48f7-9868-ed75ff07534e';
  u178 uuid := '4514b6e9-0d1e-4321-a996-fc8f96423c9c';
  u120 uuid := 'cb4f9d0b-6b15-4f16-be31-ded530a7cb45';
  u121 uuid := '90f4d3fc-317a-482d-b80a-a5199811b3ea';
  u114 uuid := 'efbe0d72-b26d-4a54-8a97-0f935e7b5077';
  st_av  uuid := '03b9208f-703d-446a-9899-863396126c05';
  st_sd  uuid := '4361efb7-2bb3-432f-b5c9-6b3a05ae1a3d';
  st_sep uuid := '14ad40c0-70e5-4833-803f-2e0caac0c2d0';
  WHO text := ' [30-Nov-2026: unit shift on Rashid''s approval — asked by Waqar Landlord through Naseer Afridi]';
  n int;
BEGIN
  PERFORM public._rms_actor('Rashid Manzoor', 'desk');

  -- ── A. GF-185 -> GF-178 ──
  UPDATE public.reservations SET client_name = 'Hafiz Shah Islam', note = concat(note, WHO), updated_at = now()
   WHERE id = 'c85cb2be-2b0a-40b2-9f90-6bd09c25e8bd' AND unit_id = u178 AND status = 'active'
     AND COALESCE(token_amount,0) = 0 AND requested_by_agent_id IS NOT NULL;
  GET DIAGNOSTICS n = ROW_COUNT; IF n <> 1 THEN RAISE EXCEPTION 'A1: % rows', n; END IF;

  UPDATE public.sales SET unit_id = u178, notes = concat(notes, WHO), updated_at = now()
   WHERE id = '3bee194c-81c5-4ab1-b2de-b83c85379118' AND unit_id = u185 AND status = 'active';
  GET DIAGNOSTICS n = ROW_COUNT; IF n <> 1 THEN RAISE EXCEPTION 'A2: % rows', n; END IF;

  UPDATE public.reservations SET unit_id = u178, note = concat(note, WHO), updated_at = now()
   WHERE id = '1221384b-2d7e-45d1-972b-7dc7fc1ac615' AND unit_id = u185 AND status = 'converted'
     AND token_amount = 1000000 AND converted_sale_id = '3bee194c-81c5-4ab1-b2de-b83c85379118';
  GET DIAGNOSTICS n = ROW_COUNT; IF n <> 1 THEN RAISE EXCEPTION 'A3: % rows', n; END IF;

  UPDATE public.units SET status_id = st_sd, notes = concat(notes, WHO), updated_at = now()
   WHERE id = u178 AND status_id <> st_sd;
  GET DIAGNOSTICS n = ROW_COUNT; IF n <> 1 THEN RAISE EXCEPTION 'A4: % rows', n; END IF;

  UPDATE public.reservations SET status = 'cancelled', cancelled_at = now(), updated_at = now(),
         note = concat(note, ' Closed: the unit now carries sale SAL-2026-0025')
   WHERE id = 'c85cb2be-2b0a-40b2-9f90-6bd09c25e8bd' AND unit_id = u178 AND status = 'active';
  GET DIAGNOSTICS n = ROW_COUNT; IF n <> 1 THEN RAISE EXCEPTION 'A5: % rows', n; END IF;

  UPDATE public.units SET status_id = st_av, notes = concat(notes, WHO), updated_at = now()
   WHERE id = u185 AND status_id = st_sd;
  GET DIAGNOSTICS n = ROW_COUNT; IF n <> 1 THEN RAISE EXCEPTION 'A6: % rows', n; END IF;

  -- ── B. GF-120 + GF-121 -> GF-114 ──
  UPDATE public.reservations SET status = 'cancelled', cancelled_at = now(), note = concat(note, WHO), updated_at = now()
   WHERE id = '75bb0800-7c63-4f43-8528-00670ac20484' AND unit_id = u114 AND status = 'active' AND COALESCE(token_amount,0) = 0;
  GET DIAGNOSTICS n = ROW_COUNT; IF n <> 1 THEN RAISE EXCEPTION 'B1: % rows', n; END IF;

  UPDATE public.reservations SET unit_id = u114, updated_at = now(),
         note = concat(note, ' Shifted from GF-120 to GF-114 with Token #153, #163, #174 (15,00,000); GF-121 also merged into GF-114', WHO)
   WHERE id = '0dce74b9-6811-4a90-b724-a7d4b007625d' AND unit_id = u120 AND status = 'active'
     AND token_amount = 1500000 AND token_received;
  GET DIAGNOSTICS n = ROW_COUNT; IF n <> 1 THEN RAISE EXCEPTION 'B2: % rows', n; END IF;

  UPDATE public.units SET status_id = st_sep, notes = concat(notes, WHO), updated_at = now()
   WHERE id = u114 AND status_id <> st_sep;
  GET DIAGNOSTICS n = ROW_COUNT; IF n <> 1 THEN RAISE EXCEPTION 'B3: % rows', n; END IF;

  UPDATE public.sale_approval_forms SET unit_id = u114, unit_code = 'GF-114',
         reservation_id = '0dce74b9-6811-4a90-b724-a7d4b007625d', updated_at = now()
   WHERE id = '470d50e2-28d7-496d-ab76-8b37eb2b2d03' AND unit_id = u121 AND status = 'draft';
  GET DIAGNOSTICS n = ROW_COUNT; IF n <> 1 THEN RAISE EXCEPTION 'B4: % rows', n; END IF;

  UPDATE public.reservations SET note = concat(note, ' Closed: GF-121 merged into GF-114', WHO), updated_at = now()
   WHERE id = 'e04e1517-e375-4569-8474-e6e1686600b1' AND unit_id = u121 AND status = 'active' AND COALESCE(token_amount,0) = 0;
  GET DIAGNOSTICS n = ROW_COUNT; IF n <> 1 THEN RAISE EXCEPTION 'B5: % rows', n; END IF;

  UPDATE public.units SET status_id = st_av, notes = concat(notes, WHO), updated_at = now()
   WHERE id = u120 AND status_id = st_sep;
  GET DIAGNOSTICS n = ROW_COUNT; IF n <> 1 THEN RAISE EXCEPTION 'B6: % rows', n; END IF;

  UPDATE public.units SET status_id = st_av, notes = concat(notes, WHO), updated_at = now()
   WHERE id = u121 AND status_id = st_sep;
  GET DIAGNOSTICS n = ROW_COUNT; IF n <> 1 THEN RAISE EXCEPTION 'B7: % rows', n; END IF;

  -- ── end-state checks ──
  IF EXISTS (SELECT 1 FROM public.reservations WHERE unit_id IN (u185, u120, u121) AND status = 'active') THEN
    RAISE EXCEPTION 'an opened unit still has an active hold'; END IF;
  IF (SELECT status FROM public.reservations WHERE id = 'e04e1517-e375-4569-8474-e6e1686600b1') <> 'cancelled' THEN
    RAISE EXCEPTION 'GF-121 hold was not closed'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.reservations WHERE id = '0dce74b9-6811-4a90-b724-a7d4b007625d'
                  AND unit_id = u114 AND status = 'active' AND token_received AND token_amount = 1500000 AND unit_status_id = st_sep) THEN
    RAISE EXCEPTION 'GF-114 token hold is not active / Sold - Entry Pending'; END IF;
END $m$;
