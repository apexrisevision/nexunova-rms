-- ══ Sale Approval Form: Modify, with a trail (20261130d) ══
-- APPLIED 30-Nov-2026 as 20261130123428, on the owner's yes.
-- Owner, 30-Nov-2026: "SAF mai edit option b do k agar kisi ka data change karna ho to SAF ko edit karo to sale form
-- mai b aur jahan jahaan data ja raha hai wahan change ho jai ... modify ka option ho jis ka trail b mojood ho".
-- His choices: the buyer side first (no price / discount / plan / dates), and a buyer change reaches the client's
-- record for all of that client's units.
--
-- An approved form is locked (_saf_lock) and saf_supersede refuses once the sale exists, so a sale's form could not
-- change at all. Now:
--   saf_modify_start(form)  → a DRAFT copy of the sale's current form (new SAF number, supersedes the old one,
--                             modifies_sale_id = the sale). The money and the deal are copied, not re-read.
--   saf_save                → on such a draft, the deal (plan, discount, schedule, sale date) cannot change; buyer,
--                             nominee, photos, agent, sub-agent and commission can.
--   saf_modify_submit(form, reason)
--                           → the reason is required. Every changed field is listed (old → new) on the new form
--                             (modify_changes), the changes are written to the client and the sale, the new form is
--                             approved on that sale and the old one is SUPERSEDED (kept, with its PDF).
--                             clients / sales / sale_approval_forms are audited by _trg_audit, with this reason.
-- Refused: a CNIC that is another client's (a different person = transfer, not a correction); a new agent when
-- commission has already been paid on the sale. The nominee is written on the sale; on the client record only when
-- the client has no other active sale (one buyer, two units, two nominees — 20261125a).
-- saf_submit needs no change: it already refuses a unit with an active sale, so a modification can never make a sale.

ALTER TABLE public.sale_approval_forms
  ADD COLUMN IF NOT EXISTS modifies_sale_id uuid REFERENCES public.sales(id),
  ADD COLUMN IF NOT EXISTS modify_reason text,
  ADD COLUMN IF NOT EXISTS modify_changes jsonb;

CREATE OR REPLACE FUNCTION public.saf_modify_start(p_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE c jsonb := public._saf_me(); v_old public.sale_approval_forms; v_new public.sale_approval_forms;
        v_open uuid; v_no int; v_id uuid := gen_random_uuid(); v_now timestamptz := now();
BEGIN
  IF c IS NULL THEN RETURN jsonb_build_object('success', false, 'error', 'no_session'); END IF;
  IF NOT (c->>'prepare')::boolean THEN RETURN jsonb_build_object('success', false, 'error', 'forbidden'); END IF;
  SELECT * INTO v_old FROM public.sale_approval_forms
   WHERE id = p_id AND company_id = (c->>'company_id')::uuid FOR UPDATE;
  IF NOT FOUND THEN RETURN jsonb_build_object('success', false, 'error', 'not_found'); END IF;
  IF v_old.status <> 'approved' OR v_old.sale_id IS NULL OR v_old.superseded_by IS NOT NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'not_modifiable',
      'message', 'Only the current approved form of a sale can be modified.'); END IF;
  IF NOT EXISTS (SELECT 1 FROM public.sales s WHERE s.id = v_old.sale_id AND s.status = 'active'
                    AND s.unit_id = v_old.unit_id AND s.saf_id = v_old.id) THEN
    RETURN jsonb_build_object('success', false, 'error', 'sale_moved',
      'message', 'The sale on this form is no longer active on ' || v_old.unit_code || ' with this form.'); END IF;

  -- a modification already open for this sale: open it
  SELECT id INTO v_open FROM public.sale_approval_forms WHERE modifies_sale_id = v_old.sale_id AND status = 'draft' LIMIT 1;
  IF v_open IS NOT NULL THEN
    RETURN jsonb_build_object('success', true, 'existing', true, 'saf', public._saf_view(v_open)); END IF;
  IF EXISTS (SELECT 1 FROM public.sale_approval_forms WHERE unit_id = v_old.unit_id AND status IN ('draft','submitted','verified')) THEN
    RETURN jsonb_build_object('success', false, 'error', 'open_form_exists',
      'message', 'This unit already has a form in progress.'); END IF;

  INSERT INTO public.saf_counters (company_id, last_no) VALUES (v_old.company_id, 1)
  ON CONFLICT (company_id) DO UPDATE SET last_no = public.saf_counters.last_no + 1
  RETURNING last_no INTO v_no;

  v_new := jsonb_populate_record(NULL::public.sale_approval_forms, to_jsonb(v_old) || jsonb_build_object(
    'id', v_id, 'saf_no', 'SAF-' || lpad(v_no::text, 4, '0'), 'status', 'draft',
    'supersedes_id', v_old.id, 'superseded_by', NULL, 'sale_id', NULL,
    'modifies_sale_id', v_old.sale_id, 'modify_reason', NULL, 'modify_changes', NULL,
    'created_at', v_now, 'updated_at', v_now,
    'prepared_by', (c->>'user_id')::uuid, 'prepared_by_name', c->>'name', 'prepared_at', v_now,
    'submitted_by', NULL, 'submitted_by_name', NULL, 'submitted_at', NULL,
    'accounts_verified_by', NULL, 'accounts_verified_by_name', NULL, 'accounts_verified_at', NULL,
    'approved_by', NULL, 'approved_by_name', NULL, 'approved_at', NULL,
    'approved_by_sales_user', NULL, 'approved_by_approver', NULL,
    'rejected_by', NULL, 'rejected_by_name', NULL, 'rejected_at', NULL, 'reject_reason', NULL,
    'rejected_by_sales_user', NULL, 'rejected_by_approver', NULL,
    'filed_by', NULL, 'filed_by_name', NULL, 'filed_at', NULL,
    'pdf_path', NULL, 'pdf_sha256', NULL, 'snapshot', NULL, 'snapshot_hash', NULL));
  INSERT INTO public.sale_approval_forms SELECT v_new.*;
  RETURN jsonb_build_object('success', true, 'saf', public._saf_view(v_id));
END $function$;

-- saf_save: as live, plus the modification block (20261130d)
CREATE OR REPLACE FUNCTION public.saf_save(p_id uuid, p_input jsonb, p_commit boolean DEFAULT true)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE c jsonb := public._saf_me(); v_row public.sale_approval_forms;
        v_in jsonb := public._saf_inputs(p_input); v_f jsonb; v_agent uuid; v_dir uuid; v_dir_name text;
        c_deal constant text[] := ARRAY['plan_type','standard_discount_pct','discount_amount','discount_pct','discount_reason',
                                        'discount_approved_by','discount_beyond_standard','net_price','dp_pct','dp_amount',
                                        'installment_count','installment_amount','first_due_date','balloon_amount',
                                        'balloon_due_date','schedule_json','sale_date','dp_balance'];
BEGIN
  IF c IS NULL THEN RETURN jsonb_build_object('success', false, 'error', 'no_session'); END IF;
  IF NOT (c->>'prepare')::boolean THEN RETURN jsonb_build_object('success', false, 'error', 'forbidden'); END IF;
  SELECT * INTO v_row FROM public.sale_approval_forms
   WHERE id = p_id AND company_id = (c->>'company_id')::uuid FOR UPDATE;
  IF NOT FOUND THEN RETURN jsonb_build_object('success', false, 'error', 'not_found'); END IF;
  IF v_row.status <> 'draft' THEN
    RETURN jsonb_build_object('success', false, 'error', 'not_draft',
      'message', 'Only a draft can be changed. This form is ' || v_row.status || '.'); END IF;
  -- 20261130d: a modification of a made sale changes the people on it, never the deal
  IF v_row.modifies_sale_id IS NOT NULL THEN v_in := v_in - c_deal; END IF;

  v_agent := COALESCE(NULLIF(v_in->>'agent_id', '')::uuid, v_row.agent_id);
  IF v_agent IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.agents a WHERE a.id = v_agent
        AND a.company_id = v_row.company_id AND a.project_id = v_row.project_id) THEN
    RETURN jsonb_build_object('success', false, 'error', 'bad_agent', 'message', 'That agent is not on this project.'); END IF;
  v_dir := COALESCE(NULLIF(v_in->>'discount_approved_by', '')::uuid, v_row.discount_approved_by);
  IF v_dir IS NOT NULL THEN
    SELECT su.full_name INTO v_dir_name FROM public.sales_users su
     WHERE su.id = v_dir AND su.company_id = v_row.company_id AND su.role = 'director';
    IF v_dir_name IS NULL AND v_row.modifies_sale_id IS NOT NULL THEN v_dir_name := v_row.discount_approved_by_name; END IF;
    IF v_dir_name IS NULL THEN
      RETURN jsonb_build_object('success', false, 'error', 'bad_director', 'message', 'Discount approved by must be a director.'); END IF;
  END IF;

  v_f := to_jsonb(v_row) || v_in;
  IF v_agent IS DISTINCT FROM v_row.agent_id THEN
    v_f := v_f || jsonb_build_object('commission_standard_pct', public._saf_std_commission(v_row.company_id, v_row.project_id, v_agent));
    IF NOT (v_in ? 'commission_pct') THEN v_f := v_f - 'commission_pct'; END IF;
  END IF;
  IF (v_f->>'plan_type') IS DISTINCT FROM v_row.plan_type AND NOT (v_in ? 'discount_amount') THEN
    v_f := v_f - 'discount_amount';
  END IF;
  v_f := public._saf_compute(v_f);
  IF v_row.modifies_sale_id IS NOT NULL THEN
    -- the deal exactly as the sale has it; the commission on that net price
    v_f := v_f || (SELECT jsonb_object_agg(k, to_jsonb(v_row)->k) FROM unnest(c_deal) k)
               || jsonb_build_object('commission_amount', round(v_row.net_price * COALESCE((v_f->>'commission_pct')::numeric, 0) / 100, 0),
                                     'schedule_total', (SELECT COALESCE(sum((e->>'amount_due')::numeric), 0) FROM jsonb_array_elements(v_row.schedule_json) e));
  END IF;

  IF NOT COALESCE(p_commit, true) THEN
    RETURN jsonb_build_object('success', true, 'preview', true,
      'saf', v_f || jsonb_build_object('flags', public._saf_flags(v_f), 'problems', public._saf_problems(v_f)));
  END IF;

  UPDATE public.sale_approval_forms SET
    plan_type = v_f->>'plan_type', standard_discount_pct = (v_f->>'standard_discount_pct')::numeric,
    discount_amount = (v_f->>'discount_amount')::numeric, discount_pct = (v_f->>'discount_pct')::numeric,
    discount_reason = NULLIF(btrim(v_f->>'discount_reason'), ''),
    discount_approved_by = v_dir, discount_approved_by_name = v_dir_name,
    discount_beyond_standard = (v_f->>'discount_beyond_standard')::boolean,
    net_price = (v_f->>'net_price')::numeric, dp_pct = (v_f->>'dp_pct')::numeric, dp_amount = (v_f->>'dp_amount')::numeric,
    installment_count = (v_f->>'installment_count')::int, installment_amount = (v_f->>'installment_amount')::numeric,
    first_due_date = (v_f->>'first_due_date')::date,
    balloon_amount = (v_f->>'balloon_amount')::numeric, balloon_due_date = (v_f->>'balloon_due_date')::date,
    schedule_json = v_f->'schedule_json', sale_date = (v_f->>'sale_date')::date,
    buyer_name = NULLIF(btrim(v_f->>'buyer_name'), ''), buyer_relation = NULLIF(v_f->>'buyer_relation', ''),
    buyer_father = NULLIF(btrim(v_f->>'buyer_father'), ''), buyer_cnic = NULLIF(btrim(v_f->>'buyer_cnic'), ''),
    buyer_phone = NULLIF(btrim(v_f->>'buyer_phone'), ''), buyer_address = NULLIF(btrim(v_f->>'buyer_address'), ''),
    buyer_current_address = NULLIF(btrim(v_f->>'buyer_current_address'), ''),
    buyer_name_reason = NULLIF(btrim(v_f->>'buyer_name_reason'), ''),
    co_buyer = CASE WHEN jsonb_typeof(v_f->'co_buyer') = 'object' THEN v_f->'co_buyer' END,
    nominee  = CASE WHEN jsonb_typeof(v_f->'nominee')  = 'object' THEN v_f->'nominee'  END,
    buyer_photo_url   = public._saf_photo_ok(v_row.company_id, v_f->>'buyer_photo_url'),
    nominee_photo_url = public._saf_photo_ok(v_row.company_id, v_f->>'nominee_photo_url'),
    dp_balance = (v_f->>'dp_balance')::numeric,
    agent_id = v_agent, agent_name = (SELECT a.full_name FROM public.agents a WHERE a.id = v_agent),
    sub_agent_name = NULLIF(btrim(v_f->>'sub_agent_name'), ''),
    commission_standard_pct = (v_f->>'commission_standard_pct')::numeric,
    commission_pct = (v_f->>'commission_pct')::numeric, commission_amount = (v_f->>'commission_amount')::numeric,
    commission_reason = NULLIF(btrim(v_f->>'commission_reason'), ''),
    updated_at = now()
  WHERE id = p_id;
  RETURN jsonb_build_object('success', true, 'saf', public._saf_view(p_id));
END $function$;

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
        nm_new jsonb; nm_old jsonb;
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
   WHERE cl.id = v_sale.client_id;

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

REVOKE ALL ON FUNCTION public.saf_modify_start(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.saf_modify_submit(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.saf_modify_start(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.saf_modify_submit(uuid, text) TO authenticated;
