-- 20261229d · EVERY COMMENT REACHES EVERYONE
-- Rashid, 29-Dec-2026: "agar user koi b comment kare to us ka notification b sab k pass jana chahiye k falan banday ne falan post
-- pe comment kiya". Until now a plain comment reached only the office, the people it tagged and those who had commented on
-- that post themselves. Now every comment of the last 30 days is a line in every other signed-in bell ("X commented on
-- <post>"), a tag still reads "X mentioned you", and nobody gets a line for their own comment. Nothing else changes.

CREATE OR REPLACE FUNCTION public.link_notifs(p_token text)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
DECLARE v_l public.availability_links := public._link_by_token(p_token); v_me public.link_accounts; v_appr boolean;
        v_seen timestamptz; v_base timestamptz; v_items jsonb;
BEGIN
  IF v_l.id IS NULL OR NOT public._link_session_ok(v_l) THEN RETURN jsonb_build_object('success', false, 'error', 'not_available'); END IF;
  v_me := public._link_session_account(v_l.company_id);
  IF v_me.id IS NULL THEN RETURN jsonb_build_object('success', true, 'unread', 0, 'items', '[]'::jsonb); END IF;
  v_appr := public._link_is_approver(v_me);
  v_seen := COALESCE(v_me.notif_seen_at, v_me.updates_seen_at, now() - interval '3 days');
  -- read / unread, as Facebook: a notification stays unread until it is opened or all are marked read
  v_base := COALESCE(v_me.notif_read_all_at, now() - interval '2 days');

  WITH n AS (
    SELECT 'post' AS type, 'p:' || u.id::text AS nid, u.created_at AS at,
           jsonb_build_object('update_id', u.id, 'kind', u.kind, 'title', u.title,
                              'by', (SELECT full_name FROM public.link_accounts WHERE id = u.created_by)) AS d
      FROM public.link_updates u
     WHERE u.company_id = v_l.company_id AND u.removed_at IS NULL AND u.created_by IS DISTINCT FROM v_me.id
       AND u.created_at > now() - interval '30 days'
    UNION ALL
    SELECT CASE WHEN v_me.id = ANY (c.mentions) OR c.mention_all THEN 'mention' ELSE 'comment' END, 'c:' || c.id::text, c.created_at,
           jsonb_build_object('update_id', c.update_id, 'comment_id', c.id, 'by', a.full_name, 'office', COALESCE(a.is_approver, false),
                              'snippet', left(c.body, 90), 'title', u.title)
      FROM public.link_update_comments c
      JOIN public.link_accounts a ON a.id = c.account_id
      JOIN public.link_updates u ON u.id = c.update_id AND u.removed_at IS NULL
     WHERE c.company_id = v_l.company_id AND c.removed_at IS NULL AND c.account_id <> v_me.id
       AND c.created_at > now() - interval '30 days'
    UNION ALL
    SELECT 'unit', 'u:' || l.id::text, l.changed_at,
           jsonb_build_object('unit', un.unit_no, 'floor', un.floor_label, 'area', un.area, 'area_unit', un.area_unit,
                              'utype', (SELECT type_name FROM public.category_unit_types t WHERE t.id = un.unit_type_id),
                              'from', so.status_name, 'to', sn.status_name, 'free', COALESCE(sn.is_available, false))
      FROM public.audit_logs l
      JOIN public.units un ON un.id::text = l.record_id AND un.company_id = v_l.company_id
                          AND (v_l.project_id IS NULL OR un.project_id = v_l.project_id)
      LEFT JOIN public.category_unit_statuses so ON so.id::text = l.old_data ->> 'status_id'
      LEFT JOIN public.category_unit_statuses sn ON sn.id::text = l.new_data ->> 'status_id'
     WHERE l.company_id = v_l.company_id AND l.table_name = 'units' AND l.action = 'UPDATE'
       AND 'status_id' = ANY (l.changed_fields) AND l.changed_at > now() - interval '7 days'
       AND sn.status_name IS NOT NULL
  ), top AS (
    SELECT n.*, (n.at > v_base AND NOT EXISTS (SELECT 1 FROM public.link_notif_reads r WHERE r.account_id = v_me.id AND r.nid = n.nid)) AS unread
      FROM n ORDER BY at DESC LIMIT 60)
  SELECT COALESCE(jsonb_agg(jsonb_build_object('type', type, 'id', nid, 'at', at, 'unread', unread, 'new', unread AND at > v_seen) || d ORDER BY at DESC), '[]'::jsonb)
    INTO v_items FROM top;

  RETURN jsonb_build_object('success', true, 'seen_at', v_seen,
    'unread', (SELECT count(*) FROM jsonb_array_elements(v_items) e WHERE (e ->> 'new')::boolean),
    'items', v_items);
END $$;
