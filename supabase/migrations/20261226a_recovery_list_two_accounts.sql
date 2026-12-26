-- APPLIED 2026-12-26 as version 20261226064300 (Rashid: "yes")
-- 20261226a: the Recovery List on the reservation link only for Rashid and Tanvir (Rashid,
-- 26-Dec-2026: "recovery list, isay Tanvir Hussain k login aur mere apnay login Rashid Manzoor
-- k ilawa sab se hide karo").
-- * link_accounts.can_recovery (default false); true for two accounts, keyed on id:
--   Rashid MANZOOR (4fc63346...) and Tanvir Hassnain (626fcf8a..., the only Tanvir on the link).
-- * get_recovery_list (live body, one block added after the link lookup): a caller whose signed-in
--   account lacks can_recovery gets enabled=false and no rows, password or not. The page already
--   hides the button on enabled=false, so no page change. The password stays as a second lock.
ALTER TABLE public.link_accounts ADD COLUMN IF NOT EXISTS can_recovery boolean NOT NULL DEFAULT false;

DO $$
DECLARE v_n int;
BEGIN
  UPDATE public.link_accounts SET can_recovery = true, updated_at = now()
   WHERE id IN ('4fc63346-a308-4bb7-a3a5-8ce8b67266fa', '626fcf8a-c150-437e-931e-2d195f856287')
     AND company_id = '96d210e7-e63b-4ef0-b1d0-74e622eac7ce' AND status = 'approved';
  GET DIAGNOSTICS v_n = ROW_COUNT;
  IF v_n <> 2 THEN RAISE EXCEPTION 'expected 2 accounts, found %', v_n; END IF;
  INSERT INTO public.link_access_log (account_id, link_id, action, by_account, note)
  SELECT x, 'd8dc6234-8bff-45aa-a242-841d3bb983b9', 'set_recovery', '4fc63346-a308-4bb7-a3a5-8ce8b67266fa',
         'Recovery List allowed (Rashid, 26-Dec-2026)'
    FROM unnest(ARRAY['4fc63346-a308-4bb7-a3a5-8ce8b67266fa', '626fcf8a-c150-437e-931e-2d195f856287']::uuid[]) x;
END $$;

CREATE OR REPLACE FUNCTION public.get_recovery_list(p_token text, p_password text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE v_link public.availability_links; v_pr uuid; v_hash text; v_tries int; v_ok boolean;
        v_rows jsonb; v_acc public.link_accounts;
BEGIN
  SELECT * INTO v_link FROM public.availability_links
   WHERE token_hash = public._availability_token_hash(p_token)
     AND NOT revoked AND (expires_at IS NULL OR expires_at > now()) AND public._link_session_ok(availability_links);
  IF NOT FOUND THEN RETURN jsonb_build_object('success', false, 'error', 'no'); END IF;
  v_pr := v_link.project_id;
  /* only the signed-in accounts Rashid named may see the list (link_accounts.can_recovery);
     everyone else is told the link has no list, so the button stays hidden */
  v_acc := public._link_session_account(v_link.company_id);
  IF NOT COALESCE(v_acc.can_recovery, false) THEN
    RETURN jsonb_build_object('success', false, 'error', 'no', 'enabled', false);
  END IF;
  SELECT recovery_password_hash INTO v_hash FROM public.projects WHERE id = v_pr;

  /* no password sent: the page only asks whether this link has the list at
     all, to know whether to show the button. Not a try, not counted. */
  IF p_password IS NULL OR btrim(p_password) = '' THEN
    RETURN jsonb_build_object('success', false, 'error', 'no', 'enabled', v_hash IS NOT NULL);
  END IF;

  SELECT count(*) INTO v_tries FROM public.recovery_list_attempts
   WHERE link_id = v_link.id AND NOT ok AND at > now() - interval '1 hour';
  IF v_tries >= 10 THEN
    RETURN jsonb_build_object('success', false, 'error', 'too_many', 'enabled', true);
  END IF;

  v_ok := v_hash IS NOT NULL
          AND v_hash = public._availability_token_hash(p_password || ':recovery:' || v_pr::text);
  /* written down before it is judged */
  INSERT INTO public.recovery_list_attempts (link_id, ok) VALUES (v_link.id, v_ok);
  IF NOT v_ok THEN
    RETURN jsonb_build_object('success', false, 'error', 'no', 'enabled', v_hash IS NOT NULL);
  END IF;

  WITH nfd AS (
    /* the latest NexuFinance money into each unit (token top-ups are booked there, not in RMS): a voucher
       with a cash or bank line that adds to the unit. A journal that only moves tokens between units
       (JV-0095, LG-10 becoming a corridor) is not money from the client and does not count. */
    SELECT x.ukey, max(x.voucher_date) AS d FROM (
      SELECT a.ukey, a.voucher_id, a.voucher_date, sum(a.amount) AS amt
        FROM public._nf_token_alloc(v_link.company_id, NULL) a
       GROUP BY a.ukey, a.voucher_id, a.voucher_date) x
     WHERE x.amt > 0
       AND EXISTS (SELECT 1 FROM public.nf_voucher_legs g
                    WHERE g.voucher_id = x.voucher_id AND g.account_code IN ('10100','10200','10300'))
     GROUP BY x.ukey
  ), sold AS (
    SELECT u.id AS unit_id, u.unit_no,
           COALESCE(NULLIF(u.floor_label, ''), 'Floor ' || COALESCE(u.floor_no::text, '-')) AS floor,
           COALESCE(f.sort_order, u.floor_no, 999) AS fsort,
           c.full_name AS client, NULLIF(btrim(c.phone_primary), '') AS phone,
           /* C/O: the agent on the sale, else whoever asked for the hold */
           COALESCE(NULLIF(btrim(a.full_name), ''),
                    (SELECT NULLIF(btrim(x.requested_by_name), '') FROM public.reservations x
                      WHERE x.converted_sale_id = s.id ORDER BY x.created_at DESC LIMIT 1)) AS co,
           s.sale_number,
           COALESCE(s.total_amount, 0) AS basic,
           COALESCE(s.discount, 0) AS discount,
           COALESCE(s.net_amount, 0) AS final,
           COALESCE(dp.due, s.down_payment, 0) AS dp,
           COALESCE(dp.paid, 0) AS received,
           COALESCE(dp.left_, GREATEST(COALESCE(s.down_payment, 0), 0)) AS dp_left,
           /* the last money on the file, whatever its kind: cash, bank, cheque or adjustment */
           (SELECT max(p.payment_date) FROM public.payments p
             WHERE p.sale_id = s.id AND p.status <> 'cancelled' AND COALESCE(p.amount, 0) <> 0) AS last_date,
           true AS in_rms
      FROM public.sales s
      JOIN public.units u ON u.id = s.unit_id
      LEFT JOIN public.floors f ON f.id = u.floor_id
      LEFT JOIN public.clients c ON c.id = s.client_id
      LEFT JOIN public.agents a ON a.id = s.agent_id
      LEFT JOIN LATERAL (
        SELECT sum(i.amount_due) AS due, sum(COALESCE(i.amount_paid, 0)) AS paid,
               sum(GREATEST(COALESCE(i.amount_due, 0) - COALESCE(i.amount_paid, 0), 0)) AS left_
          FROM public.installments i
         WHERE i.sale_id = s.id AND i.installment_type = 'down_payment') dp ON true
     WHERE u.project_id = v_pr AND s.status = 'active'
  ), tok AS (
    SELECT u.id AS unit_id, u.unit_no,
           COALESCE(NULLIF(u.floor_label, ''), 'Floor ' || COALESCE(u.floor_no::text, '-')) AS floor,
           COALESCE(f.sort_order, u.floor_no, 999) AS fsort,
           NULLIF(btrim(r.client_name), '') AS client, NULLIF(btrim(r.client_phone), '') AS phone,
           COALESCE(NULLIF(btrim(r.requested_by_name), ''), NULLIF(btrim(su.full_name), ''),
                    NULLIF(btrim(ag.full_name), '')) AS co,
           NULL::text AS sale_number,
           COALESCE(u.base_price, 0) AS basic, 0::numeric AS discount,
           COALESCE(u.base_price, 0) AS final,
           round(COALESCE(u.base_price, 0) * 0.30) AS dp,
           r.token_amount AS received,
           GREATEST(round(COALESCE(u.base_price, 0) * 0.30) - r.token_amount, 0) AS dp_left,
           /* the hold's own date, a later payment taken on the link, or the latest NexuFinance money into the unit */
           GREATEST((r.created_at AT TIME ZONE 'Asia/Karachi')::date,
                    (SELECT max(lp.paid_on) FROM public.link_payment_receipts lp
                      WHERE lp.applied_reservation_id = r.id AND lp.status = 'verified'),
                    (SELECT n.d FROM nfd n WHERE n.ukey = public._nf_unit_no_key(u.unit_no))) AS last_date,
           false AS in_rms
      FROM public.reservations r
      JOIN public.units u ON u.id = r.unit_id
      LEFT JOIN public.floors f ON f.id = u.floor_id
      LEFT JOIN public.sales_users su ON su.id = r.requested_by_sales_user_id
      LEFT JOIN public.agents ag ON ag.id = r.requested_by_agent_id
     WHERE u.project_id = v_pr AND r.status = 'active'
       AND r.token_received AND COALESCE(r.token_amount, 0) > 0
       AND NOT EXISTS (SELECT 1 FROM sold x WHERE x.unit_id = u.id)
  ), alls AS (SELECT * FROM sold UNION ALL SELECT * FROM tok)
  SELECT COALESCE(jsonb_agg(jsonb_build_object(
           'unit', unit_no, 'floor', floor, 'client', client, 'phone', phone, 'co', co, 'sale', sale_number,
           'basic', basic, 'discount', discount, 'final', final, 'dp', dp,
           'received', received, 'dp_left', dp_left, 'last_date', last_date, 'rms', in_rms)
         ORDER BY fsort, COALESCE(NULLIF(substring(unit_no FROM '([0-9]+)$'), '')::int, 0), unit_no), '[]'::jsonb)
    INTO v_rows FROM alls;

  RETURN jsonb_build_object(
    'success', true,
    'project', (SELECT project_name FROM public.projects WHERE id = v_pr),
    'company', (SELECT COALESCE(c.display_name, c.company_name)
                  FROM public.projects p JOIN public.companies c ON c.id = p.company_id WHERE p.id = v_pr),
    'as_of', now(),
    'rows', v_rows);
END
$function$;
