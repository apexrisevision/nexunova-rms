-- 20261229c · @MENTIONS IN COMMENTS
-- Rashid, 29-Dec-2026: "commend mai @ likhnay pe jitnay pe registered ya approved users hain un ka naam aa jai ... aur
-- @ all se tamam approved users ko notification chala jai k user x tag you in a comment aur phir click karnay pe direct
-- us comment pe ... copy total style of facebook". As on Facebook, where @everyone belongs to a group's admins, @all is
-- the approver's (Rashid's); anyone signed in can tag one or more people by name.
--   link_update_comments.mentions     the accounts tagged (approved, same company; checked here, never trusted)
--   link_update_comments.mention_all  @all, kept only when the approver wrote it
-- The bell gains "X mentioned you in a comment"; a tagged person does not get the plain "commented" line for the same
-- comment twice.

ALTER TABLE public.link_update_comments ADD COLUMN IF NOT EXISTS mentions uuid[] NOT NULL DEFAULT '{}';
ALTER TABLE public.link_update_comments ADD COLUMN IF NOT EXISTS mention_all boolean NOT NULL DEFAULT false;

-- the people a comment can tag: approved logins of this link's company, names only
CREATE OR REPLACE FUNCTION public.link_mention_list(p_token text)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
DECLARE v_l public.availability_links := public._link_by_token(p_token); v_me public.link_accounts;
BEGIN
  IF v_l.id IS NULL OR NOT public._link_session_ok(v_l) THEN RETURN jsonb_build_object('success', false, 'error', 'not_available'); END IF;
  v_me := public._link_session_account(v_l.company_id);
  IF v_me.id IS NULL THEN RETURN jsonb_build_object('success', false, 'error', 'forbidden'); END IF;
  RETURN jsonb_build_object('success', true, 'can_all', public._link_is_approver(v_me),
    'people', COALESCE((SELECT jsonb_agg(jsonb_build_object('id', a.id, 'name', a.full_name, 'office', COALESCE(a.is_approver, false)) ORDER BY lower(a.full_name))
                          FROM public.link_accounts a
                         WHERE a.company_id = v_l.company_id AND a.status = 'approved' AND a.id <> v_me.id
                           AND NULLIF(btrim(a.full_name), '') IS NOT NULL), '[]'::jsonb));
END $$;

-- comment, now with tags. The 3-argument form is replaced by this one (p_mentions / p_all default to none).
DROP FUNCTION IF EXISTS public.link_comment_add(text, uuid, text);
CREATE OR REPLACE FUNCTION public.link_comment_add(p_token text, p_update uuid, p_body text, p_mentions uuid[] DEFAULT '{}', p_all boolean DEFAULT false)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_l public.availability_links := public._link_by_token(p_token); v_me public.link_accounts;
        v_b text := btrim(COALESCE(p_body, '')); v_id uuid; v_m uuid[];
BEGIN
  IF v_l.id IS NULL OR NOT public._link_session_ok(v_l) THEN RETURN jsonb_build_object('success', false, 'error', 'not_available'); END IF;
  v_me := public._link_session_account(v_l.company_id);
  IF v_me.id IS NULL THEN RETURN jsonb_build_object('success', false, 'error', 'Log in to comment.'); END IF;
  IF v_b = '' THEN RETURN jsonb_build_object('success', false, 'error', 'Write something first.'); END IF;
  IF char_length(v_b) > 1000 THEN RETURN jsonb_build_object('success', false, 'error', 'The comment is too long (1,000 letters at most).'); END IF;
  IF NOT EXISTS (SELECT 1 FROM public.link_updates WHERE id = p_update AND company_id = v_l.company_id AND removed_at IS NULL) THEN
    RETURN jsonb_build_object('success', false, 'error', 'This post was removed.');
  END IF;
  IF (SELECT count(*) FROM public.link_update_comments WHERE account_id = v_me.id AND created_at > now() - interval '10 minutes') >= 20 THEN
    RETURN jsonb_build_object('success', false, 'error', 'Too many comments at once. Try again in a few minutes.');
  END IF;
  -- only real, approved people of this company, never oneself, at most 20
  SELECT COALESCE(array_agg(a.id), '{}') INTO v_m
    FROM (SELECT DISTINCT a.id FROM public.link_accounts a
           WHERE a.id = ANY (COALESCE(p_mentions, '{}')) AND a.company_id = v_l.company_id AND a.status = 'approved' AND a.id <> v_me.id
           LIMIT 20) a;
  INSERT INTO public.link_update_comments (update_id, company_id, account_id, body, mentions, mention_all)
  VALUES (p_update, v_l.company_id, v_me.id, v_b, v_m, COALESCE(p_all, false) AND public._link_is_approver(v_me))
  RETURNING id INTO v_id;
  RETURN jsonb_build_object('success', true, 'id', v_id, 'tagged', COALESCE(array_length(v_m, 1), 0));
END $$;

-- one post in full: each comment now says whom it tagged (names), so the page can mark them
CREATE OR REPLACE FUNCTION public.link_update_get(p_token text, p_id uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
DECLARE v_l public.availability_links := public._link_by_token(p_token); v_me public.link_accounts; v_u public.link_updates;
BEGIN
  IF v_l.id IS NULL OR NOT public._link_session_ok(v_l) THEN RETURN jsonb_build_object('success', false, 'error', 'not_available'); END IF;
  v_me := public._link_session_account(v_l.company_id);
  SELECT * INTO v_u FROM public.link_updates WHERE id = p_id AND company_id = v_l.company_id AND removed_at IS NULL;
  IF v_u.id IS NULL THEN RETURN jsonb_build_object('success', false, 'error', 'This post was removed.'); END IF;
  RETURN jsonb_build_object('success', true, 'signed_in', v_me.id IS NOT NULL, 'can_moderate', public._link_is_approver(v_me),
    'post', jsonb_build_object('id', v_u.id, 'kind', v_u.kind, 'title', v_u.title, 'body', v_u.body, 'event_at', v_u.event_at,
              'place', v_u.place, 'pinned', v_u.pinned, 'created_at', v_u.created_at,
              'by', (SELECT full_name FROM public.link_accounts WHERE id = v_u.created_by)),
    'rx', public._link_update_rx(v_u.id, v_me.id),
    'comments', COALESCE((
      SELECT jsonb_agg(jsonb_build_object('id', c.id, 'body', c.body, 'created_at', c.created_at, 'by', a.full_name,
               'office', COALESCE(a.is_approver, false), 'mine', c.account_id = v_me.id, 'all', c.mention_all,
               'tags', COALESCE((SELECT jsonb_agg(t.full_name) FROM public.link_accounts t WHERE t.id = ANY (c.mentions)), '[]'::jsonb),
               'me_tagged', v_me.id = ANY (c.mentions) OR (c.mention_all AND c.account_id <> v_me.id)) ORDER BY c.created_at)
        FROM public.link_update_comments c JOIN public.link_accounts a ON a.id = c.account_id
       WHERE c.update_id = v_u.id AND c.removed_at IS NULL), '[]'::jsonb));
END $$;

REVOKE ALL ON FUNCTION public.link_mention_list(text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.link_comment_add(text, uuid, text, uuid[], boolean) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.link_mention_list(text) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.link_comment_add(text, uuid, text, uuid[], boolean) TO anon, authenticated;

-- the bell: a tag is its own line, "X mentioned you in a comment" (the same id as the comment, so it is never twice)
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
       AND (v_appr OR v_me.id = ANY (c.mentions) OR c.mention_all OR c.created_at >= (SELECT min(m.created_at) FROM public.link_update_comments m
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

