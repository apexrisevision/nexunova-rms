-- 20261229a · COMMENTS, REACTIONS AND THE BELL ON THE LINK
-- Rashid, 28/29-Dec-2026: every post is a small blog that people can comment on and react to; the bell carries
-- Facebook-style notifications - "X commented on the post" (a tap opens that post at that comment), a new post, and
-- every change of a unit's status (hold, reserve, sale, release; a tap opens a small window with the unit, floor,
-- size and what changed). No messages / letters: the bell only.
--   link_update_comments   comments on a post; removing one only stamps removed_at
--   link_update_reactions  going / celebrate / like, one of each per person per post (going only on events)
--   link_accounts.notif_seen_at   the bell's count = notifications newer than this
-- Unit changes are read from audit_logs (units.status_id), unit number, floor, size and status names only: never a
-- client, an amount or who made the change. RLS on and no table grants; reached only through the functions below,
-- behind the same gate as every link function.

CREATE TABLE IF NOT EXISTS public.link_update_comments (
  id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  update_id   uuid NOT NULL REFERENCES public.link_updates(id) ON DELETE CASCADE,
  company_id  uuid NOT NULL REFERENCES public.companies(id) ON DELETE CASCADE,
  account_id  uuid NOT NULL REFERENCES public.link_accounts(id),
  body        text NOT NULL CHECK (char_length(btrim(body)) BETWEEN 1 AND 1000),
  created_at  timestamptz NOT NULL DEFAULT now(),
  removed_at  timestamptz,
  removed_by  uuid REFERENCES public.link_accounts(id)
);
CREATE INDEX IF NOT EXISTS link_update_comments_upd_idx ON public.link_update_comments (update_id, created_at) WHERE removed_at IS NULL;
CREATE INDEX IF NOT EXISTS link_update_comments_co_idx ON public.link_update_comments (company_id, created_at DESC) WHERE removed_at IS NULL;
ALTER TABLE public.link_update_comments ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.link_update_comments FROM PUBLIC, anon, authenticated;

CREATE TABLE IF NOT EXISTS public.link_update_reactions (
  update_id   uuid NOT NULL REFERENCES public.link_updates(id) ON DELETE CASCADE,
  account_id  uuid NOT NULL REFERENCES public.link_accounts(id),
  kind        text NOT NULL CHECK (kind IN ('going', 'celebrate', 'like')),
  created_at  timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (update_id, account_id, kind)
);
ALTER TABLE public.link_update_reactions ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.link_update_reactions FROM PUBLIC, anon, authenticated;

ALTER TABLE public.link_accounts ADD COLUMN IF NOT EXISTS notif_seen_at timestamptz;

-- reaction counts and this login's own, for one post
CREATE OR REPLACE FUNCTION public._link_update_rx(p_update uuid, p_me uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT jsonb_build_object(
    'going',     (SELECT count(*) FROM public.link_update_reactions WHERE update_id = p_update AND kind = 'going'),
    'celebrate', (SELECT count(*) FROM public.link_update_reactions WHERE update_id = p_update AND kind = 'celebrate'),
    'like',      (SELECT count(*) FROM public.link_update_reactions WHERE update_id = p_update AND kind = 'like'),
    'mine',      COALESCE((SELECT jsonb_agg(kind) FROM public.link_update_reactions WHERE update_id = p_update AND account_id = p_me), '[]'::jsonb),
    'comments',  (SELECT count(*) FROM public.link_update_comments WHERE update_id = p_update AND removed_at IS NULL))
$$;
REVOKE ALL ON FUNCTION public._link_update_rx(uuid, uuid) FROM PUBLIC, anon, authenticated;

-- ── one post in full: the article, its reactions and its comments ──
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
               'office', COALESCE(a.is_approver, false), 'mine', c.account_id = v_me.id) ORDER BY c.created_at)
        FROM public.link_update_comments c JOIN public.link_accounts a ON a.id = c.account_id
       WHERE c.update_id = v_u.id AND c.removed_at IS NULL), '[]'::jsonb));
END $$;

-- ── comment (any approved login); at most 20 in 10 minutes ──
CREATE OR REPLACE FUNCTION public.link_comment_add(p_token text, p_update uuid, p_body text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_l public.availability_links := public._link_by_token(p_token); v_me public.link_accounts;
        v_b text := btrim(COALESCE(p_body, '')); v_id uuid;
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
  INSERT INTO public.link_update_comments (update_id, company_id, account_id, body) VALUES (p_update, v_l.company_id, v_me.id, v_b)
  RETURNING id INTO v_id;
  RETURN jsonb_build_object('success', true, 'id', v_id);
END $$;

-- ── remove a comment: its writer, or the approver ──
CREATE OR REPLACE FUNCTION public.link_comment_remove(p_token text, p_id uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_l public.availability_links := public._link_by_token(p_token); v_me public.link_accounts; v_id uuid;
BEGIN
  IF v_l.id IS NULL OR NOT public._link_session_ok(v_l) THEN RETURN jsonb_build_object('success', false, 'error', 'not_available'); END IF;
  v_me := public._link_session_account(v_l.company_id);
  IF v_me.id IS NULL THEN RETURN jsonb_build_object('success', false, 'error', 'forbidden'); END IF;
  UPDATE public.link_update_comments SET removed_at = now(), removed_by = v_me.id
   WHERE id = p_id AND company_id = v_l.company_id AND removed_at IS NULL
     AND (account_id = v_me.id OR public._link_is_approver(v_me))
  RETURNING id INTO v_id;
  IF v_id IS NULL THEN RETURN jsonb_build_object('success', false, 'error', 'forbidden'); END IF;
  RETURN jsonb_build_object('success', true);
END $$;

-- ── react: a tap adds it, a second tap takes it back ──
CREATE OR REPLACE FUNCTION public.link_react(p_token text, p_update uuid, p_kind text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_l public.availability_links := public._link_by_token(p_token); v_me public.link_accounts; v_u public.link_updates;
        v_k text := lower(btrim(COALESCE(p_kind, '')));
BEGIN
  IF v_l.id IS NULL OR NOT public._link_session_ok(v_l) THEN RETURN jsonb_build_object('success', false, 'error', 'not_available'); END IF;
  v_me := public._link_session_account(v_l.company_id);
  IF v_me.id IS NULL THEN RETURN jsonb_build_object('success', false, 'error', 'Log in to react.'); END IF;
  SELECT * INTO v_u FROM public.link_updates WHERE id = p_update AND company_id = v_l.company_id AND removed_at IS NULL;
  IF v_u.id IS NULL THEN RETURN jsonb_build_object('success', false, 'error', 'This post was removed.'); END IF;
  IF v_k NOT IN ('going', 'celebrate', 'like') OR (v_k = 'going' AND v_u.kind <> 'event') THEN
    RETURN jsonb_build_object('success', false, 'error', 'bad_kind');
  END IF;
  IF EXISTS (SELECT 1 FROM public.link_update_reactions WHERE update_id = v_u.id AND account_id = v_me.id AND kind = v_k) THEN
    DELETE FROM public.link_update_reactions WHERE update_id = v_u.id AND account_id = v_me.id AND kind = v_k;
  ELSE
    INSERT INTO public.link_update_reactions (update_id, account_id, kind) VALUES (v_u.id, v_me.id, v_k);
  END IF;
  RETURN jsonb_build_object('success', true, 'rx', public._link_update_rx(v_u.id, v_me.id));
END $$;

-- ── the bell: new posts, comments, and unit status changes of the last 7 days ──
-- comments reach: the approver - every comment by someone else; everyone else - comments by others on a post they
-- commented on, after their own first comment there.
CREATE OR REPLACE FUNCTION public.link_notifs(p_token text)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
DECLARE v_l public.availability_links := public._link_by_token(p_token); v_me public.link_accounts; v_appr boolean;
        v_seen timestamptz; v_items jsonb;
BEGIN
  IF v_l.id IS NULL OR NOT public._link_session_ok(v_l) THEN RETURN jsonb_build_object('success', false, 'error', 'not_available'); END IF;
  v_me := public._link_session_account(v_l.company_id);
  IF v_me.id IS NULL THEN RETURN jsonb_build_object('success', true, 'unread', 0, 'items', '[]'::jsonb); END IF;
  v_appr := public._link_is_approver(v_me);
  v_seen := COALESCE(v_me.notif_seen_at, v_me.updates_seen_at, now() - interval '3 days');

  WITH n AS (
    SELECT 'post' AS type, u.id::text AS nid, u.created_at AS at,
           jsonb_build_object('update_id', u.id, 'kind', u.kind, 'title', u.title,
                              'by', (SELECT full_name FROM public.link_accounts WHERE id = u.created_by)) AS d
      FROM public.link_updates u
     WHERE u.company_id = v_l.company_id AND u.removed_at IS NULL AND u.created_by IS DISTINCT FROM v_me.id
       AND u.created_at > now() - interval '30 days'
    UNION ALL
    SELECT 'comment', c.id::text, c.created_at,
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
    SELECT 'unit', l.id::text, l.changed_at,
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
  ), top AS (SELECT * FROM n ORDER BY at DESC LIMIT 60)
  SELECT COALESCE(jsonb_agg(jsonb_build_object('type', type, 'id', nid, 'at', at, 'new', at > v_seen) || d ORDER BY at DESC), '[]'::jsonb)
    INTO v_items FROM top;

  RETURN jsonb_build_object('success', true, 'seen_at', v_seen,
    'unread', (SELECT count(*) FROM jsonb_array_elements(v_items) e WHERE (e ->> 'new')::boolean),
    'items', v_items);
END $$;

CREATE OR REPLACE FUNCTION public.link_notifs_seen(p_token text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_l public.availability_links := public._link_by_token(p_token); v_me public.link_accounts;
BEGIN
  IF v_l.id IS NULL OR NOT public._link_session_ok(v_l) THEN RETURN jsonb_build_object('success', false, 'error', 'not_available'); END IF;
  v_me := public._link_session_account(v_l.company_id);
  IF v_me.id IS NULL THEN RETURN jsonb_build_object('success', true); END IF;
  UPDATE public.link_accounts SET notif_seen_at = now(), updates_seen_at = now() WHERE id = v_me.id;
  RETURN jsonb_build_object('success', true);
END $$;

REVOKE ALL ON FUNCTION public.link_update_get(text, uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.link_comment_add(text, uuid, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.link_comment_remove(text, uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.link_react(text, uuid, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.link_notifs(text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.link_notifs_seen(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.link_update_get(text, uuid) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.link_comment_add(text, uuid, text) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.link_comment_remove(text, uuid) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.link_react(text, uuid, text) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.link_notifs(text) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.link_notifs_seen(text) TO anon, authenticated;
