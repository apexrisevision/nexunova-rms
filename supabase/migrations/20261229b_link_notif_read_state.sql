-- 20261229b · THE BELL READS LIKE FACEBOOK
-- Rashid, 29-Dec-2026: "notification check honay k baad jaisay Facebook mai check aur un checked notification un highlight hoti
-- waisay hee karo". The count on the bell clears when the bell is opened (notif_seen_at, as before); each notification
-- stays unread until it is opened, or until "Mark all as read" (notif_read_all_at). Notification ids are now prefixed by
-- kind (p: / c: / u:) so a post, a comment and an audit row can never share one.

ALTER TABLE public.link_accounts ADD COLUMN IF NOT EXISTS notif_read_all_at timestamptz;

CREATE TABLE IF NOT EXISTS public.link_notif_reads (
  account_id uuid NOT NULL REFERENCES public.link_accounts(id) ON DELETE CASCADE,
  nid        text NOT NULL CHECK (char_length(nid) <= 80),
  read_at    timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (account_id, nid)
);
ALTER TABLE public.link_notif_reads ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.link_notif_reads FROM PUBLIC, anon, authenticated;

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
    SELECT 'comment', 'c:' || c.id::text, c.created_at,
           jsonb_build_object('update_id', c.update_id, 'comment_id', c.id, 'by', a.full_name, 'office', COALESCE(a.is_approver, false),
                              'snippet', left(c.body, 90), 'title', u.title)
      FROM public.link_update_comments c
      JOIN public.link_accounts a ON a.id = c.account_id
      JOIN public.link_updates u ON u.id = c.update_id AND u.removed_at IS NULL
     WHERE c.company_id = v_l.company_id AND c.removed_at IS NULL AND c.account_id <> v_me.id
       AND c.created_at > now() - interval '30 days'
       AND (v_appr OR c.created_at >= (SELECT min(m.created_at) FROM public.link_update_comments m
                                       WHERE m.update_id = c.update_id AND m.account_id = v_me.id AND m.removed_at IS NULL))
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

-- one notification opened
CREATE OR REPLACE FUNCTION public.link_notif_read(p_token text, p_nid text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_l public.availability_links := public._link_by_token(p_token); v_me public.link_accounts;
BEGIN
  IF v_l.id IS NULL OR NOT public._link_session_ok(v_l) THEN RETURN jsonb_build_object('success', false, 'error', 'not_available'); END IF;
  v_me := public._link_session_account(v_l.company_id);
  IF v_me.id IS NULL OR p_nid IS NULL OR p_nid !~ '^[pcu]:[0-9a-f-]{1,40}$' THEN RETURN jsonb_build_object('success', false, 'error', 'bad'); END IF;
  INSERT INTO public.link_notif_reads (account_id, nid) VALUES (v_me.id, p_nid) ON CONFLICT DO NOTHING;
  RETURN jsonb_build_object('success', true);
END $$;

-- mark all as read
CREATE OR REPLACE FUNCTION public.link_notifs_read_all(p_token text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_l public.availability_links := public._link_by_token(p_token); v_me public.link_accounts;
BEGIN
  IF v_l.id IS NULL OR NOT public._link_session_ok(v_l) THEN RETURN jsonb_build_object('success', false, 'error', 'not_available'); END IF;
  v_me := public._link_session_account(v_l.company_id);
  IF v_me.id IS NULL THEN RETURN jsonb_build_object('success', false, 'error', 'bad'); END IF;
  UPDATE public.link_accounts SET notif_read_all_at = now(), notif_seen_at = now(), updates_seen_at = now() WHERE id = v_me.id;
  DELETE FROM public.link_notif_reads WHERE account_id = v_me.id;
  RETURN jsonb_build_object('success', true);
END $$;

REVOKE ALL ON FUNCTION public.link_notif_read(text, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.link_notifs_read_all(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.link_notif_read(text, text) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.link_notifs_read_all(text) TO anon, authenticated;
