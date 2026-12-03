-- ══ SAF Modify: a new CNIC moves only THIS unit to a new client (20261203b) ══
-- APPLIED 03-Dec-2026 as 20261203103419, on Rashid's yes.
-- CNICs and phone numbers taken out of this file on 03-Dec-2026 before the push (the repo is public); the live run checked
-- the two CNICs as well. The logic is otherwise the same as what was applied.
-- Requested by Rashid Manzoor (CFO), 03-Dec-2026: SAF-0036 modified GF-112 (SAF-0020) and the change showed on GF-176 as well.
-- Why: Subhan Ullah (CLT-2026-0012) bought GF-112 (SAL-2026-0017) and GF-176 (SAL-2026-0018). On 30-Nov
-- SAF-0036 put GF-112 in the name of Muhammad Ishfaq, a different person with a different CNIC. saf_modify_submit
-- (20261130d) wrote the new buyer onto the shared client record, so GF-176 now also showed Muhammad Ishfaq.
--
-- 1. saf_modify_submit: when the CNIC changes and the client has another active unit, a new client is made from the form
--    and only this sale and its payments move to it; the old client and its other units are not touched. A change with
--    the same CNIC (a spelling, mobile or address correction of the same person) still corrects the client for all units.
--    The move is listed on the form's changes as "Client: old → new". Nothing else in the function changes.
-- 2. GF-112 / GF-176 put right: CLT-2026-0012 gets back its seven fields exactly as audit_logs recorded them before SAF-0036
--    (name, father, CNIC, phone, both addresses, photo), so GF-176 is Subhan Ullah again; a new client is made for Muhammad
--    Ishfaq with SAF-0036's buyer and nominee; GF-112's sale and its 3 payments (10,000 + 5,00,000 + 17,00,000) move to him.
--    GF-176's sale and its 2 payments stay with CLT-2026-0012. No amount, schedule, form or NF voucher changes. The audit
--    triggers record every row with the reason.

CREATE OR REPLACE FUNCTION public.saf_modify_submit(p_id uuid, p_reason text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE c jsonb := public._saf_me(); v_row public.sale_approval_forms; v_old public.sale_approval_forms;
        v_sale public.sales; v_p jsonb; v_ch jsonb := '[]'::jsonb; v_now timestamptz := now(); v_snap jsonb;
        o jsonb; n jsonb; k record; v_ov text; v_nv text; v_other text; v_cnic text; v_kin boolean;
        v_reason text := btrim(COALESCE(p_reason, ''));
        nm_new jsonb; nm_old jsonb; v_split boolean; v_new_client uuid; v_from text;
BEGIN
  IF c IS NULL THEN RETURN jsonb_build_object('success', false, 'error', 'no_session'); END IF;
  IF NOT (c->>'prepare')::boolean THEN RETURN jsonb_build_object('success', false, 'error', 'forbidden'); END IF;
  SELECT * INTO v_row FROM public.sale_approval_forms
   WHERE id = p_id AND company_id = (c->>'company_id')::uuid FOR UPDATE;
  IF NOT FOUND THEN RETURN jsonb_build_object('success', false, 'error', 'not_found'); END IF;
  IF v_row.status <> 'draft' OR v_row.modifies_sale_id IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'not_modification', 'message', 'This form is not an open modification.'); END IF;
  IF length(v_reason) < 10 THEN
    RETURN jsonb_build_object('success', false, 'error', 'reason_required',
      'message', 'Write why it is being changed (at least 10 letters).'); END IF;

  SELECT * INTO v_old FROM public.sale_approval_forms WHERE id = v_row.supersedes_id FOR UPDATE;
  IF NOT FOUND OR v_old.status <> 'approved' OR v_old.superseded_by IS NOT NULL OR v_old.sale_id IS DISTINCT FROM v_row.modifies_sale_id THEN
    RETURN jsonb_build_object('success', false, 'error', 'stale',
      'message', 'The form this modifies is no longer the sale''s current form. Discard this draft and start again.'); END IF;
  SELECT * INTO v_sale FROM public.sales WHERE id = v_row.modifies_sale_id FOR UPDATE;
  IF NOT FOUND OR v_sale.status <> 'active' OR v_sale.unit_id <> v_row.unit_id OR v_sale.saf_id IS DISTINCT FROM v_old.id THEN
    RETURN jsonb_build_object('success', false, 'error', 'sale_moved',
      'message', 'The sale is no longer active on ' || v_row.unit_code || ' with ' || v_old.saf_no || '.'); END IF;

  v_p := public._saf_problems(to_jsonb(v_row) || jsonb_build_object('schedule_total',
           (SELECT COALESCE(sum((e->>'amount_due')::numeric), 0) FROM jsonb_array_elements(v_row.schedule_json) e)));
  IF jsonb_array_length(v_p) > 0 THEN
    RETURN jsonb_build_object('success', false, 'error', 'incomplete', 'problems', v_p,
      'message', 'This form cannot be saved yet: ' || (v_p->>0)); END IF;
  -- the deal must be the sale's own (saf_save never changes it on a modification)
  IF (v_row.plan_type, v_row.net_price, v_row.discount_amount, v_row.dp_amount, v_row.sale_date, v_row.schedule_json::text,
      v_row.receipts::text, v_row.total_received, v_row.unit_id)
     IS DISTINCT FROM (v_old.plan_type, v_old.net_price, v_old.discount_amount, v_old.dp_amount, v_old.sale_date,
      v_old.schedule_json::text, v_old.receipts::text, v_old.total_received, v_old.unit_id) THEN
    RAISE EXCEPTION 'saf_modify_submit: % differs from % in the deal', v_row.saf_no, v_old.saf_no; END IF;

  -- what changed, old → new, in the order of the form
  o := to_jsonb(v_old); n := to_jsonb(v_row);
  FOR k IN SELECT * FROM (VALUES
      (1, '{buyer_name}', 'Buyer name'), (2, '{buyer_relation}', 'S/O, D/O or W/O'), (3, '{buyer_father}', 'Father / husband'),
      (4, '{buyer_cnic}', 'CNIC'), (5, '{buyer_phone}', 'Phone'), (6, '{buyer_address}', 'Permanent address'),
      (7, '{buyer_current_address}', 'Current address'), (8, '{buyer_photo_url}', 'Buyer photo'),
      (9, '{buyer_name_reason}', 'Why not the name on the hold'),
      (10, '{nominee,name}', 'Nominee name'), (11, '{nominee,relation}', 'Nominee relation'), (12, '{nominee,cnic}', 'Nominee CNIC'),
      (13, '{nominee,phone}', 'Nominee phone'), (14, '{nominee,address}', 'Nominee address'), (15, '{nominee_photo_url}', 'Nominee photo'),
      (16, '{agent_name}', 'Agent'), (17, '{sub_agent_name}', 'Sub-agent'), (18, '{commission_pct}', 'Commission %'),
      (19, '{commission_reason}', 'Commission reason')) AS t(ord, path, label) ORDER BY ord
  LOOP
    v_ov := NULLIF(btrim(o #>> k.path::text[]), ''); v_nv := NULLIF(btrim(n #>> k.path::text[]), '');
    IF k.path = '{buyer_cnic}' THEN
      CONTINUE WHEN public._saf_digits(v_ov) IS NOT DISTINCT FROM public._saf_digits(v_nv);
    ELSIF k.path = '{commission_pct}' THEN
      CONTINUE WHEN v_ov::numeric IS NOT DISTINCT FROM v_nv::numeric;
    ELSE
      CONTINUE WHEN v_ov IS NOT DISTINCT FROM v_nv;
    END IF;
    v_ch := v_ch || jsonb_build_object('field', k.path, 'label', k.label, 'old', v_ov, 'new', v_nv);
  END LOOP;
  IF jsonb_array_length(v_ch) = 0 THEN
    RETURN jsonb_build_object('success', false, 'error', 'nothing_changed', 'message', 'Nothing on the form has changed.'); END IF;

  -- a different person is a transfer, not a correction
  v_cnic := public._saf_digits(v_row.buyer_cnic);
  IF v_cnic IS DISTINCT FROM public._saf_digits(v_old.buyer_cnic) THEN
    SELECT cl.client_code || ' ' || cl.full_name INTO v_other FROM public.clients cl
     WHERE cl.company_id = v_row.company_id AND cl.id <> v_sale.client_id
       AND regexp_replace(COALESCE(cl.cnic, ''), '[^0-9]', '', 'g') = v_cnic LIMIT 1;
    IF v_other IS NOT NULL THEN
      RETURN jsonb_build_object('success', false, 'error', 'cnic_other_client',
        'message', 'CNIC ' || v_row.buyer_cnic || ' is client ' || v_other || '. A different buyer is a transfer, not a correction.'); END IF;
  END IF;
  IF v_row.agent_id IS DISTINCT FROM v_old.agent_id
     AND EXISTS (SELECT 1 FROM public.agent_commission_payments WHERE sale_id = v_sale.id) THEN
    RETURN jsonb_build_object('success', false, 'error', 'commission_paid',
      'message', 'Commission has already been paid to ' || COALESCE(v_old.agent_name, 'the agent') || ' on this sale, so the agent cannot be changed here.'); END IF;

  PERFORM set_config('rms.audit_reason', v_row.saf_no || ' modifies ' || v_old.saf_no || ': ' || v_reason, true);
  nm_new := COALESCE(v_row.nominee, '{}'::jsonb); nm_old := COALESCE(v_old.nominee, '{}'::jsonb);
  -- the client's own nominee only when this is the client's only active sale
  v_kin := NOT EXISTS (SELECT 1 FROM public.sales s WHERE s.client_id = v_sale.client_id AND s.status = 'active' AND s.id <> v_sale.id);

  -- a new CNIC on a client who has other units is a different person for THIS unit only (20261203b):
  -- a new client is made from the form and this sale and its payments move to it; the old client and
  -- its other units are not touched. The same CNIC is the same person: the client is corrected for all units.
  v_split := v_cnic IS DISTINCT FROM public._saf_digits(v_old.buyer_cnic) AND NOT v_kin;
  IF v_split THEN
    SELECT cl.client_code || ' ' || cl.full_name INTO v_from FROM public.clients cl WHERE cl.id = v_sale.client_id;
    INSERT INTO public.clients (company_id, project_id, client_code, full_name, father_name, cnic, phone_primary,
                                address, country, status, overseas_local, next_of_kin_name, next_of_kin_relation,
                                next_of_kin_cnic, next_of_kin_phone, next_of_kin_address, client_photo_url, next_of_kin_photo_url, notes, created_by, current_address)
    VALUES (v_row.company_id, v_row.project_id, public.generate_client_code(v_row.company_id, v_row.project_id),
            v_row.buyer_name, v_row.buyer_father, regexp_replace(v_cnic, '^(\d{5})(\d{7})(\d)$', '\1-\2-\3'), v_row.buyer_phone,
            v_row.buyer_address, 'Pakistan', 'active', 'local',
            NULLIF(btrim(nm_new->>'name'), ''), NULLIF(btrim(nm_new->>'relation'), ''), NULLIF(btrim(nm_new->>'cnic'), ''),
            NULLIF(btrim(nm_new->>'phone'), ''), NULLIF(btrim(nm_new->>'address'), ''),
            v_row.buyer_photo_url, v_row.nominee_photo_url,
            'From ' || v_row.saf_no || ' (' || COALESCE(v_row.buyer_relation, '') || ' ' || COALESCE(v_row.buyer_father, '') || '): '
              || v_row.unit_code || ' moved from ' || v_from, (c->>'user_id')::uuid,
            NULLIF(btrim(v_row.buyer_current_address), ''))
    RETURNING id INTO v_new_client;
    UPDATE public.sales SET client_id = v_new_client WHERE id = v_sale.id;
    UPDATE public.payments SET client_id = v_new_client WHERE sale_id = v_sale.id AND client_id = v_sale.client_id;
    v_ch := v_ch || jsonb_build_object('field', '{client}', 'label', 'Client', 'old', v_from,
              'new', (SELECT cl.client_code || ' ' || cl.full_name FROM public.clients cl WHERE cl.id = v_new_client));
  END IF;

  -- the client: only the fields that changed on the form, so later edits made on the client stay
  UPDATE public.clients cl SET
    full_name     = CASE WHEN v_row.buyer_name IS DISTINCT FROM v_old.buyer_name THEN v_row.buyer_name ELSE cl.full_name END,
    father_name   = CASE WHEN v_row.buyer_father IS DISTINCT FROM v_old.buyer_father THEN v_row.buyer_father ELSE cl.father_name END,
    cnic          = CASE WHEN v_cnic IS DISTINCT FROM public._saf_digits(v_old.buyer_cnic)
                         THEN regexp_replace(v_cnic, '^(\d{5})(\d{7})(\d)$', '\1-\2-\3') ELSE cl.cnic END,
    phone_primary = CASE WHEN v_row.buyer_phone IS DISTINCT FROM v_old.buyer_phone THEN v_row.buyer_phone ELSE cl.phone_primary END,
    address       = CASE WHEN v_row.buyer_address IS DISTINCT FROM v_old.buyer_address THEN v_row.buyer_address ELSE cl.address END,
    current_address = CASE WHEN v_row.buyer_current_address IS DISTINCT FROM v_old.buyer_current_address
                           THEN v_row.buyer_current_address ELSE cl.current_address END,
    client_photo_url = CASE WHEN v_row.buyer_photo_url IS DISTINCT FROM v_old.buyer_photo_url
                            THEN v_row.buyer_photo_url ELSE cl.client_photo_url END,
    next_of_kin_name     = CASE WHEN v_kin AND nm_new->>'name' IS DISTINCT FROM nm_old->>'name'
                                THEN NULLIF(btrim(nm_new->>'name'), '') ELSE cl.next_of_kin_name END,
    next_of_kin_relation = CASE WHEN v_kin AND nm_new->>'relation' IS DISTINCT FROM nm_old->>'relation'
                                THEN NULLIF(btrim(nm_new->>'relation'), '') ELSE cl.next_of_kin_relation END,
    next_of_kin_cnic     = CASE WHEN v_kin AND nm_new->>'cnic' IS DISTINCT FROM nm_old->>'cnic'
                                THEN NULLIF(btrim(nm_new->>'cnic'), '') ELSE cl.next_of_kin_cnic END,
    next_of_kin_phone    = CASE WHEN v_kin AND nm_new->>'phone' IS DISTINCT FROM nm_old->>'phone'
                                THEN NULLIF(btrim(nm_new->>'phone'), '') ELSE cl.next_of_kin_phone END,
    next_of_kin_address  = CASE WHEN v_kin AND nm_new->>'address' IS DISTINCT FROM nm_old->>'address'
                                THEN NULLIF(btrim(nm_new->>'address'), '') ELSE cl.next_of_kin_address END,
    next_of_kin_photo_url = CASE WHEN v_kin AND v_row.nominee_photo_url IS DISTINCT FROM v_old.nominee_photo_url
                                 THEN v_row.nominee_photo_url ELSE cl.next_of_kin_photo_url END,
    updated_at = v_now
   WHERE cl.id = v_sale.client_id AND NOT v_split;

  -- the sale: its nominee, agent and commission, the new form, and a line in its note
  UPDATE public.sales s SET
    nominee_name     = CASE WHEN nm_new->>'name' IS DISTINCT FROM nm_old->>'name' THEN NULLIF(btrim(nm_new->>'name'), '') ELSE s.nominee_name END,
    nominee_cnic     = CASE WHEN nm_new->>'cnic' IS DISTINCT FROM nm_old->>'cnic' THEN NULLIF(btrim(nm_new->>'cnic'), '') ELSE s.nominee_cnic END,
    nominee_relation = CASE WHEN nm_new->>'relation' IS DISTINCT FROM nm_old->>'relation' THEN NULLIF(btrim(nm_new->>'relation'), '') ELSE s.nominee_relation END,
    agent_id         = CASE WHEN v_row.agent_id IS DISTINCT FROM v_old.agent_id THEN v_row.agent_id ELSE s.agent_id END,
    commission_rate  = CASE WHEN v_row.commission_pct IS DISTINCT FROM v_old.commission_pct THEN v_row.commission_pct ELSE s.commission_rate END,
    saf_id = v_row.id, updated_at = v_now,
    notes = concat(s.notes, ' [' || to_char(v_now AT TIME ZONE 'Asia/Karachi', 'DD-Mon-YYYY') || ': ' || v_row.saf_no || ' modifies '
                   || v_old.saf_no || ', by ' || COALESCE(c->>'name', '') || ': ' || v_reason || ']')
   WHERE s.id = v_sale.id;

  -- the new form: on the sale, with what changed and why; then approved with its fingerprint
  UPDATE public.sale_approval_forms SET
    sale_id = v_sale.id, modify_reason = v_reason, modify_changes = v_ch, approval_route = 'plan',
    buyer_cnic = regexp_replace(v_cnic, '^(\d{5})(\d{7})(\d)$', '\1-\2-\3'),
    submitted_by = (c->>'user_id')::uuid, submitted_by_name = c->>'name', submitted_at = v_now,
    accounts_verified_by = (c->>'user_id')::uuid, accounts_verified_by_name = c->>'name', accounts_verified_at = v_now,
    filed_by = (c->>'user_id')::uuid, filed_by_name = c->>'name', filed_at = v_now, updated_at = v_now
   WHERE id = p_id;
  SELECT * INTO v_row FROM public.sale_approval_forms WHERE id = p_id;
  v_snap := (to_jsonb(v_row) || jsonb_build_object('approved_at', v_now))
            - ARRAY['snapshot','snapshot_hash','pdf_sha256','pdf_path','sale_id','superseded_by','updated_at','status',
                    'filed_by','filed_by_name','filed_at'];
  UPDATE public.sale_approval_forms SET status = 'approved', approved_at = v_now, updated_at = v_now,
    snapshot = v_snap, snapshot_hash = encode(sha256(convert_to(v_snap::text, 'UTF8')), 'hex')
   WHERE id = p_id;
  UPDATE public.sale_approval_forms SET status = 'superseded', superseded_by = p_id, updated_at = v_now
   WHERE id = v_old.id AND status = 'approved' AND superseded_by IS NULL;
  IF NOT FOUND THEN RAISE EXCEPTION 'saf_modify_submit: % could not be superseded', v_old.saf_no; END IF;

  RETURN jsonb_build_object('success', true, 'changes', v_ch, 'saf', public._saf_view(p_id));
END $function$;

DO $m$
DECLARE
  v_co    constant uuid := '96d210e7-e63b-4ef0-b1d0-74e622eac7ce';
  v_cl    constant uuid := '4fe05cdb-bd08-4621-a289-409d1e9c16a6';   -- CLT-2026-0012
  v_s112  constant uuid := '5df299d8-b4f7-454c-b8dc-9648df30342f';   -- SAL-2026-0017, GF-112
  v_s176  constant uuid := '04218390-51a7-46f1-9f47-c592be00a4b5';   -- SAL-2026-0018, GF-176
  v_by    constant uuid := '03b790d0-199b-4f5c-9010-a60a4129dc66';   -- app_users: awami (Rashid)
  cur public.clients; f public.sale_approval_forms; o jsonb; v_new uuid; v_new_code text; n int;
BEGIN
  -- the state this was written against
  SELECT * INTO cur FROM public.clients WHERE id = v_cl AND company_id = v_co AND client_code = 'CLT-2026-0012'
     AND full_name = 'Muhammad Ishfaq';
  IF NOT FOUND THEN RAISE EXCEPTION 'CLT-2026-0012 is not as expected'; END IF;
  SELECT * INTO f FROM public.sale_approval_forms WHERE saf_no = 'SAF-0036' AND company_id = v_co AND status = 'approved' AND sale_id = v_s112;
  IF NOT FOUND THEN RAISE EXCEPTION 'SAF-0036 is not the approved form of GF-112'; END IF;
  IF (SELECT count(*) FROM public.sales WHERE client_id = v_cl) <> 2
     OR NOT EXISTS (SELECT 1 FROM public.sales WHERE id = v_s112 AND client_id = v_cl AND status = 'active' AND saf_id = f.id)
     OR NOT EXISTS (SELECT 1 FROM public.sales WHERE id = v_s176 AND client_id = v_cl AND status = 'active') THEN
    RAISE EXCEPTION 'the two sales are not as expected'; END IF;
  IF (SELECT count(*) FROM public.payments WHERE client_id = v_cl) <> 5
     OR (SELECT count(*) FROM public.payments WHERE client_id = v_cl AND sale_id = v_s112) <> 3 THEN
    RAISE EXCEPTION 'the payments are not as expected'; END IF;
  SELECT a.old_data INTO o FROM public.audit_logs a
   WHERE a.table_name = 'clients' AND a.record_id::text = v_cl::text AND a.action = 'UPDATE'
     AND a.reason = 'SAF-0036 modifies SAF-0020: Waqr landlord said change the data by Name of Muhammad Ishfaq';
  GET DIAGNOSTICS n = ROW_COUNT;
  IF n <> 1 OR o->>'full_name' <> 'Subhan Ullah' OR o->>'cnic' IS NOT DISTINCT FROM cur.cnic THEN RAISE EXCEPTION 'the pre-SAF-0036 client row was not found'; END IF;

  PERFORM set_config('rms.audit_reason', 'SAF-0036 changed the buyer of GF-112 to a different person (new CNIC): GF-112 moved to its own client, '
    || 'CLT-2026-0012 put back to Subhan Ullah for GF-176 - requested by Rashid Manzoor (CFO), 03-Dec-2026', true);

  -- 1. CLT-2026-0012 back to Subhan Ullah (frees the CNIC for the new client)
  UPDATE public.clients SET full_name = o->>'full_name', father_name = o->>'father_name', cnic = o->>'cnic',
         phone_primary = o->>'phone_primary', address = o->>'address', current_address = o->>'current_address',
         client_photo_url = o->>'client_photo_url', updated_at = now()
   WHERE id = v_cl;

  -- 2. Muhammad Ishfaq, from SAF-0036
  v_new_code := public.generate_client_code(v_co, cur.project_id);
  INSERT INTO public.clients (company_id, project_id, client_code, full_name, father_name, cnic, phone_primary,
                              address, country, status, overseas_local, next_of_kin_name, next_of_kin_relation,
                              next_of_kin_cnic, next_of_kin_phone, next_of_kin_address, client_photo_url, next_of_kin_photo_url, notes, created_by, current_address)
  VALUES (v_co, cur.project_id, v_new_code, cur.full_name, cur.father_name, cur.cnic, cur.phone_primary,
          cur.address, 'Pakistan', 'active', 'local',
          NULLIF(btrim(f.nominee->>'name'), ''), NULLIF(btrim(f.nominee->>'relation'), ''), NULLIF(btrim(f.nominee->>'cnic'), ''),
          NULLIF(btrim(f.nominee->>'phone'), ''), NULLIF(btrim(f.nominee->>'address'), ''),
          cur.client_photo_url, f.nominee_photo_url,
          'From SAF-0036 (' || COALESCE(f.buyer_relation, '') || ' ' || COALESCE(f.buyer_father, '') || '): GF-112 moved from CLT-2026-0012 Subhan Ullah, 03-Dec-2026',
          v_by, cur.current_address)
  RETURNING id INTO v_new;

  -- 3. GF-112's sale and its payments
  UPDATE public.sales SET client_id = v_new, updated_at = now(),
         notes = concat(notes, ' [03-Dec-2026: moved to client ' || v_new_code || ' Muhammad Ishfaq; CLT-2026-0012 Subhan Ullah keeps GF-176 - per Rashid Manzoor, CFO]')
   WHERE id = v_s112 AND client_id = v_cl;
  GET DIAGNOSTICS n = ROW_COUNT; IF n <> 1 THEN RAISE EXCEPTION 'GF-112 sale: % rows', n; END IF;
  UPDATE public.payments SET client_id = v_new WHERE sale_id = v_s112 AND client_id = v_cl;
  GET DIAGNOSTICS n = ROW_COUNT; IF n <> 3 THEN RAISE EXCEPTION 'GF-112 payments: % rows', n; END IF;

  -- checks
  IF (SELECT count(*) FROM public.sales WHERE client_id = v_cl) <> 1 OR (SELECT count(*) FROM public.payments WHERE client_id = v_cl) <> 2
     OR (SELECT count(*) FROM public.payments WHERE client_id = v_new) <> 3 THEN RAISE EXCEPTION 'the move did not land'; END IF;
  RAISE NOTICE 'GF-112 -> % Muhammad Ishfaq; GF-176 stays CLT-2026-0012 Subhan Ullah', v_new_code;
END $m$;
