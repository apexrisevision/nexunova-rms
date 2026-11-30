-- ══ Awami Market: a new SAF for GF-178 after the unit shift (20261130b) ══
-- APPLIED 30-Nov-2026 as 20261130071858, on the owner's yes.
-- Owner, 30-Nov-2026: "GF-178 ke liye naya SAF bana do". 20261130a moved sale SAL-2026-0025 (Hafiz Shah Islam) from
-- GF-185 to GF-178; its approved, locked SAF-0028 still names GF-185.
-- The screens cannot do this: saf_submit always makes a NEW sale, and saf_supersede refuses once a sale exists.
-- So the new form is written here the way saf_supersede + saf_submit would write it, minus the sale-making step:
--   1. SAF-00NN (next number from saf_counters) = SAF-0028 copied field for field, except: unit GF-178 (unit block
--      re-read from GF-178: same floor, 171.19 sq ft, 60,000/sq ft, 1,02,71,400), supersedes SAF-0028, status approved,
--      sale_id = SAL-2026-0025, prepared/submitted/verified/approved by Rashid now, a fresh snapshot + hash, and no PDF
--      yet (the RMS makes and stores the PDF on first open, as for every form).
--      Money (receipts BRV-0042 + BRV-0045, Tokens #173 #182, 10,00,000) is copied from SAF-0028: NexuFinance still files
--      those vouchers under "GF 185" and is not touched, so a fresh read for GF-178 would find nothing.
--   2. SAF-0028 -> superseded, superseded_by the new form (the only change its lock allows). Its sale_id stays as history.
--   3. sales.saf_id -> the new form; a line is added to the sale's note.
-- Prices, discount (2,71,400), plan, buyer, nominee and commission are unchanged.

DO $m$
DECLARE
  v_co   uuid := '96d210e7-e63b-4ef0-b1d0-74e622eac7ce';
  v_sale uuid := '3bee194c-81c5-4ab1-b2de-b83c85379118';
  v_u178 uuid := '4514b6e9-0d1e-4321-a996-fc8f96423c9c';
  v_me   uuid := '03b790d0-199b-4f5c-9010-a60a4129dc66';   -- Rashid's RMS login ("Awami", owner)
  v_su   uuid := '015effd0-7ac7-4939-a1b3-dd2826ab8fba';   -- Rashid's sales_user
  v_name text := 'Rashid Manzoor';
  v_old public.sale_approval_forms; v_new public.sale_approval_forms;
  v_blk jsonb; v_no int; v_id uuid := gen_random_uuid(); v_now timestamptz := now(); v_snap jsonb; n int;
BEGIN
  PERFORM public._rms_actor(v_name, 'desk');
  SELECT * INTO v_old FROM public.sale_approval_forms
   WHERE company_id = v_co AND saf_no = 'SAF-0028' AND status = 'approved' AND sale_id = v_sale
     AND unit_code = 'GF-185' AND superseded_by IS NULL FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'SAF-0028 is not the approved GF-185 form of SAL-2026-0025'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.sales WHERE id = v_sale AND unit_id = v_u178 AND status = 'active' AND saf_id = v_old.id) THEN
    RAISE EXCEPTION 'SAL-2026-0025 is not the active sale on GF-178 carrying SAF-0028'; END IF;
  IF EXISTS (SELECT 1 FROM public.sale_approval_forms WHERE unit_id = v_u178 AND status NOT IN ('cancelled','rejected')) THEN
    RAISE EXCEPTION 'GF-178 already has a form'; END IF;

  v_blk := public._saf_unit_block(v_u178);
  IF (v_blk->>'unit_code') <> 'GF-178' OR (v_blk->>'area_sqft')::numeric <> v_old.area_sqft
     OR (v_blk->>'rate_per_sqft')::numeric <> v_old.rate_per_sqft OR (v_blk->>'base_price')::numeric <> v_old.base_price THEN
    RAISE EXCEPTION 'GF-178 is not priced like GF-185: %', v_blk; END IF;

  INSERT INTO public.saf_counters (company_id, last_no) VALUES (v_co, 1)
  ON CONFLICT (company_id) DO UPDATE SET last_no = public.saf_counters.last_no + 1
  RETURNING last_no INTO v_no;

  v_new := jsonb_populate_record(NULL::public.sale_approval_forms, to_jsonb(v_old) || jsonb_build_object(
    'id', v_id, 'saf_no', 'SAF-' || lpad(v_no::text, 4, '0'), 'status', 'submitted', 'approval_route', 'plan',
    'unit_id', v_u178, 'unit_code', v_blk->>'unit_code', 'floor_label', v_blk->>'floor_label', 'block', v_blk->>'block',
    'supersedes_id', v_old.id, 'superseded_by', NULL, 'sale_id', v_sale,
    'created_at', v_now, 'updated_at', v_now, 'money_as_of', v_now,
    'prepared_by', v_me, 'prepared_by_name', v_name, 'prepared_at', v_now,
    'submitted_by', v_me, 'submitted_by_name', v_name, 'submitted_at', v_now,
    'accounts_verified_by', v_me, 'accounts_verified_by_name', v_name, 'accounts_verified_at', v_now,
    'approved_at', v_now, 'approved_by', v_me, 'approved_by_name', v_name, 'approved_by_sales_user', v_su,
    'filed_by', NULL, 'filed_by_name', NULL, 'filed_at', NULL,
    'pdf_path', NULL, 'pdf_sha256', NULL, 'snapshot', NULL, 'snapshot_hash', NULL));
  INSERT INTO public.sale_approval_forms SELECT v_new.*;

  -- written as submitted, then approved with its snapshot in one step, as saf_submit does (the lock lets nothing
  -- change on an approved form)
  SELECT * INTO v_new FROM public.sale_approval_forms WHERE id = v_id;
  v_snap := to_jsonb(v_new) - ARRAY['snapshot','snapshot_hash','pdf_sha256','pdf_path','sale_id','superseded_by','updated_at','status',
                                    'filed_by','filed_by_name','filed_at'];
  UPDATE public.sale_approval_forms SET status = 'approved', snapshot = v_snap,
         snapshot_hash = encode(sha256(convert_to(v_snap::text, 'UTF8')), 'hex')
   WHERE id = v_id;

  UPDATE public.sale_approval_forms SET status = 'superseded', superseded_by = v_id, updated_at = v_now
   WHERE id = v_old.id AND status = 'approved' AND superseded_by IS NULL;
  GET DIAGNOSTICS n = ROW_COUNT; IF n <> 1 THEN RAISE EXCEPTION 'SAF-0028 supersede: % rows', n; END IF;

  UPDATE public.sales SET saf_id = v_id, updated_at = v_now,
         notes = concat(notes, ' [30-Nov-2026: unit shifted GF-185 -> GF-178; SAF-0028 superseded by ', v_new.saf_no, ' on Rashid''s instruction]')
   WHERE id = v_sale AND saf_id = v_old.id;
  GET DIAGNOSTICS n = ROW_COUNT; IF n <> 1 THEN RAISE EXCEPTION 'sale saf_id: % rows', n; END IF;

  -- nothing about the money or the price may differ from SAF-0028
  IF EXISTS (SELECT 1 FROM public.sale_approval_forms f WHERE f.id = v_id AND (
       f.net_price, f.discount_amount, f.dp_amount, f.installment_count, f.installment_amount, f.total_received,
       f.token_numbers, f.receipts::text, f.schedule_json::text, f.buyer_name, f.reservation_id)
       IS DISTINCT FROM (v_old.net_price, v_old.discount_amount, v_old.dp_amount, v_old.installment_count,
       v_old.installment_amount, v_old.total_received, v_old.token_numbers, v_old.receipts::text, v_old.schedule_json::text,
       v_old.buyer_name, v_old.reservation_id)) THEN
    RAISE EXCEPTION 'the new form does not carry SAF-0028''s money'; END IF;
  RAISE NOTICE 'new form %', v_new.saf_no;
END $m$;
