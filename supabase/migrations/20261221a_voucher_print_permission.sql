-- APPLIED 2026-12-21 as version 20261221093111 (Rashid: "yes").
-- 20261221a: Sharose (Awami) prints Receipt Vouchers (Rashid, 21-Dec-2026: "Sharose payment voucher ka print le
-- sakay" - voucher print only, not the Reports or Payments module - and "assign him Awami project access").
--   * Sharose is assigned the Awami project (view). That is what lets the voucher page read the payment and its
--     sale (get_payment_full / get_sale_detail are scoped by project assignment) and clears the dashboard's
--     "You are not assigned to any project yet".
--   * module_permissions.voucher_print = true puts "Print Voucher" in her sidebar: search a voucher, open it,
--     print. Her role stays staff; no other module is ticked, so the other pages stay closed.
--   * voucher_print_search is the page's search: owner/admin, or a login with voucher_print, and then only
--     payments on the projects that login is assigned to. Nothing here writes a payment.

-- may this login print vouchers? (no grant to callers: read only inside the SECURITY DEFINER search below)
CREATE OR REPLACE FUNCTION public._rms_voucher_print_ok(p_user public.app_users)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  SELECT COALESCE(p_user.module_permissions ->> 'voucher_print', '') = 'true';
$function$;
REVOKE ALL ON FUNCTION public._rms_voucher_print_ok(public.app_users) FROM PUBLIC, anon, authenticated;

-- the Print Voucher page's search: receipt no., reference no., client, unit or booking no.; empty = latest 30
CREATE OR REPLACE FUNCTION public.voucher_print_search(p_company_id uuid, p_q text DEFAULT NULL)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_me   public.app_users := public._rms_caller();
  v_q    text := NULLIF(btrim(COALESCE(p_q, '')), '');
  v_all  boolean;
  v_pids uuid[];
BEGIN
  IF v_me.id IS NULL OR v_me.company_id IS DISTINCT FROM p_company_id
     OR NOT (public._rms_is_admin(v_me) OR public._rms_voucher_print_ok(v_me)) THEN
    RAISE EXCEPTION 'not_allowed' USING ERRCODE = '42501';
  END IF;
  v_all := public._rms_is_admin(v_me);
  SELECT COALESCE(array_agg(project_id), '{}'::uuid[]) INTO v_pids
    FROM public.user_project_assignments
   WHERE company_id = p_company_id AND user_id = v_me.id AND is_active;
  RETURN COALESCE((
    SELECT jsonb_agg(t.x ORDER BY t.d DESC, t.c DESC)
      FROM (SELECT p.payment_date d, p.created_at c, jsonb_build_object(
                     'id', p.id, 'voucher_code', p.voucher_code, 'payment_code', p.payment_code,
                     'reference_no', p.reference_no, 'amount', p.amount, 'payment_date', p.payment_date,
                     'payment_method', p.payment_method, 'status', p.status,
                     'client_name', c.full_name, 'unit_no', u.unit_no, 'sale_number', s.sale_number) x
              FROM public.payments p
              JOIN public.sales        s ON s.id = p.sale_id
              LEFT JOIN public.units   u ON u.id = s.unit_id
              LEFT JOIN public.clients c ON c.id = COALESCE(p.client_id, s.client_id)
             WHERE p.company_id = p_company_id
               AND (v_all OR s.project_id = ANY(v_pids))
               AND (v_q IS NULL
                    OR p.voucher_code ILIKE '%' || v_q || '%' OR p.payment_code ILIKE '%' || v_q || '%'
                    OR p.reference_no ILIKE '%' || v_q || '%' OR c.full_name ILIKE '%' || v_q || '%'
                    OR u.unit_no ILIKE '%' || v_q || '%' OR s.sale_number ILIKE '%' || v_q || '%')
             ORDER BY p.payment_date DESC, p.created_at DESC
             LIMIT CASE WHEN v_q IS NULL THEN 30 ELSE 50 END) t), '[]'::jsonb);
END;
$function$;
REVOKE ALL ON FUNCTION public.voucher_print_search(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.voucher_print_search(uuid, text) TO authenticated;

-- Sharose: Awami project (view) + Print Voucher; role and the rest of her login unchanged
SELECT public._rms_actor('Rashid', 'owner');
SELECT set_config('rms.audit_reason', 'Awami project + Print Voucher for Sharose (Rashid, 21-Dec-2026)', true);
INSERT INTO public.user_project_assignments (company_id, user_id, project_id, access_level, is_active, assigned_by, notes)
VALUES ('96d210e7-e63b-4ef0-b1d0-74e622eac7ce', '0acfbd98-d948-4acc-bdcb-1a74dcc007d0', '59ded55b-9bc2-45b2-a372-49fc31807fa9',
        'view', true, '03b790d0-199b-4f5c-9010-a60a4129dc66', 'Print Voucher (Rashid, 21-Dec-2026)')
ON CONFLICT (user_id, project_id) DO UPDATE SET is_active = true, revoked_at = NULL, updated_at = now();
UPDATE public.app_users
   SET module_permissions = COALESCE(module_permissions, '{}'::jsonb) || '{"voucher_print": true}'::jsonb, updated_at = now()
 WHERE id = '0acfbd98-d948-4acc-bdcb-1a74dcc007d0' AND company_id = '96d210e7-e63b-4ef0-b1d0-74e622eac7ce';
