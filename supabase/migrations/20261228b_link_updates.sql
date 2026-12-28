-- 20261228b · NEWS, EVENTS AND NOTICES ON THE LINK
-- Rashid, 28-Dec-2026: "upcoming events aur news ya notification banao jis mai sab ko notification ya news ya
-- updates jain". The approver (Rashid, link_accounts.is_approver) posts from his own link login; everyone signed in
-- to that company's link sees them on the dashboard and behind a bell with an unread count.
--   link_updates           one row per post; removing one only stamps removed_at, so nothing is lost
--   link_accounts.updates_seen_at   the bell's unread = posts newer than this
-- RLS on, no table grants: the page reaches them only through the four functions below, which use the same gate as
-- every other link function (_link_by_token + _link_session_ok; posting needs _link_is_approver).

CREATE TABLE IF NOT EXISTS public.link_updates (
  id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id  uuid NOT NULL REFERENCES public.companies(id) ON DELETE CASCADE,
  kind        text NOT NULL DEFAULT 'news' CHECK (kind IN ('news', 'event', 'notice')),
  title       text NOT NULL CHECK (char_length(btrim(title)) BETWEEN 1 AND 120),
  body        text CHECK (body IS NULL OR char_length(body) <= 2000),
  event_at    timestamptz,
  place       text CHECK (place IS NULL OR char_length(place) <= 120),
  pinned      boolean NOT NULL DEFAULT false,
  created_by  uuid REFERENCES public.link_accounts(id),
  created_at  timestamptz NOT NULL DEFAULT now(),
  updated_at  timestamptz NOT NULL DEFAULT now(),
  removed_at  timestamptz,
  removed_by  uuid REFERENCES public.link_accounts(id),
  CONSTRAINT link_updates_event_needs_date CHECK (kind <> 'event' OR event_at IS NOT NULL)
);
CREATE INDEX IF NOT EXISTS link_updates_company_idx ON public.link_updates (company_id, created_at DESC) WHERE removed_at IS NULL;
ALTER TABLE public.link_updates ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.link_updates FROM PUBLIC, anon, authenticated;

ALTER TABLE public.link_accounts ADD COLUMN IF NOT EXISTS updates_seen_at timestamptz;

-- ── the feed: posts, upcoming events first, the unread count, and whether this login may post ──
CREATE OR REPLACE FUNCTION public.link_updates_list(p_token text)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
DECLARE v_l public.availability_links := public._link_by_token(p_token); v_me public.link_accounts;
BEGIN
  IF v_l.id IS NULL OR NOT public._link_session_ok(v_l) THEN
    RETURN jsonb_build_object('success', false, 'error', 'not_available');
  END IF;
  v_me := public._link_session_account(v_l.company_id);
  RETURN jsonb_build_object('success', true,
    'can_post', public._link_is_approver(v_me),
    'unread', CASE WHEN v_me.id IS NULL THEN 0 ELSE (
       SELECT count(*) FROM public.link_updates u
        WHERE u.company_id = v_l.company_id AND u.removed_at IS NULL
          AND u.created_by IS DISTINCT FROM v_me.id
          AND u.created_at > COALESCE(v_me.updates_seen_at, '-infinity'::timestamptz)) END,
    'items', COALESCE((
      SELECT jsonb_agg(jsonb_build_object(
               'id', u.id, 'kind', u.kind, 'title', u.title, 'body', u.body,
               'event_at', u.event_at, 'place', u.place, 'pinned', u.pinned,
               'created_at', u.created_at, 'updated_at', u.updated_at,
               'by', (SELECT a.full_name FROM public.link_accounts a WHERE a.id = u.created_by),
               'new', v_me.id IS NOT NULL AND u.created_by IS DISTINCT FROM v_me.id
                      AND u.created_at > COALESCE(v_me.updates_seen_at, '-infinity'::timestamptz))
             ORDER BY u.pinned DESC, u.created_at DESC)
        FROM (SELECT * FROM public.link_updates
               WHERE company_id = v_l.company_id AND removed_at IS NULL
               ORDER BY pinned DESC, created_at DESC LIMIT 60) u), '[]'::jsonb));
END $$;

-- ── the bell was opened: everything up to now is read, for this login only ──
CREATE OR REPLACE FUNCTION public.link_updates_seen(p_token text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_l public.availability_links := public._link_by_token(p_token); v_me public.link_accounts;
BEGIN
  IF v_l.id IS NULL OR NOT public._link_session_ok(v_l) THEN
    RETURN jsonb_build_object('success', false, 'error', 'not_available');
  END IF;
  v_me := public._link_session_account(v_l.company_id);
  IF v_me.id IS NULL THEN RETURN jsonb_build_object('success', true, 'unread', 0); END IF;
  UPDATE public.link_accounts SET updates_seen_at = now() WHERE id = v_me.id;
  RETURN jsonb_build_object('success', true, 'unread', 0);
END $$;

-- ── post or edit (approver only). p_id NULL = a new post ──
CREATE OR REPLACE FUNCTION public.link_update_save(p_token text, p_id uuid, p_kind text, p_title text, p_body text,
  p_event_at timestamptz, p_place text, p_pinned boolean)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_l public.availability_links := public._link_by_token(p_token); v_me public.link_accounts;
        v_kind text := lower(btrim(COALESCE(p_kind, 'news'))); v_title text := btrim(COALESCE(p_title, ''));
        v_body text := NULLIF(btrim(COALESCE(p_body, '')), ''); v_place text := NULLIF(btrim(COALESCE(p_place, '')), '');
        v_id uuid;
BEGIN
  IF v_l.id IS NULL OR NOT public._link_session_ok(v_l) THEN
    RETURN jsonb_build_object('success', false, 'error', 'not_available');
  END IF;
  v_me := public._link_session_account(v_l.company_id);
  IF NOT public._link_is_approver(v_me) THEN RETURN jsonb_build_object('success', false, 'error', 'forbidden'); END IF;
  IF v_kind NOT IN ('news', 'event', 'notice') THEN RETURN jsonb_build_object('success', false, 'error', 'Pick News, Event or Notice.'); END IF;
  IF v_title = '' THEN RETURN jsonb_build_object('success', false, 'error', 'Write a title.'); END IF;
  IF char_length(v_title) > 120 THEN RETURN jsonb_build_object('success', false, 'error', 'The title is too long (120 letters at most).'); END IF;
  IF char_length(COALESCE(v_body, '')) > 2000 THEN RETURN jsonb_build_object('success', false, 'error', 'The details are too long (2,000 letters at most).'); END IF;
  IF char_length(COALESCE(v_place, '')) > 120 THEN RETURN jsonb_build_object('success', false, 'error', 'The place is too long.'); END IF;
  IF v_kind = 'event' AND p_event_at IS NULL THEN RETURN jsonb_build_object('success', false, 'error', 'An event needs its date and time.'); END IF;

  IF p_id IS NULL THEN
    INSERT INTO public.link_updates (company_id, kind, title, body, event_at, place, pinned, created_by)
    VALUES (v_l.company_id, v_kind, v_title, v_body, CASE WHEN v_kind = 'event' THEN p_event_at END,
            CASE WHEN v_kind = 'event' THEN v_place END, COALESCE(p_pinned, false), v_me.id)
    RETURNING id INTO v_id;
  ELSE
    UPDATE public.link_updates
       SET kind = v_kind, title = v_title, body = v_body,
           event_at = CASE WHEN v_kind = 'event' THEN p_event_at END,
           place = CASE WHEN v_kind = 'event' THEN v_place END,
           pinned = COALESCE(p_pinned, false), updated_at = now()
     WHERE id = p_id AND company_id = v_l.company_id AND removed_at IS NULL
    RETURNING id INTO v_id;
    IF v_id IS NULL THEN RETURN jsonb_build_object('success', false, 'error', 'This update is no longer there.'); END IF;
  END IF;
  RETURN jsonb_build_object('success', true, 'id', v_id);
END $$;

-- ── take a post down (approver only); the row stays, stamped ──
CREATE OR REPLACE FUNCTION public.link_update_remove(p_token text, p_id uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_l public.availability_links := public._link_by_token(p_token); v_me public.link_accounts; v_id uuid;
BEGIN
  IF v_l.id IS NULL OR NOT public._link_session_ok(v_l) THEN
    RETURN jsonb_build_object('success', false, 'error', 'not_available');
  END IF;
  v_me := public._link_session_account(v_l.company_id);
  IF NOT public._link_is_approver(v_me) THEN RETURN jsonb_build_object('success', false, 'error', 'forbidden'); END IF;
  UPDATE public.link_updates SET removed_at = now(), removed_by = v_me.id
   WHERE id = p_id AND company_id = v_l.company_id AND removed_at IS NULL
  RETURNING id INTO v_id;
  IF v_id IS NULL THEN RETURN jsonb_build_object('success', false, 'error', 'This update is no longer there.'); END IF;
  RETURN jsonb_build_object('success', true);
END $$;

REVOKE ALL ON FUNCTION public.link_updates_list(text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.link_updates_seen(text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.link_update_save(text, uuid, text, text, text, timestamptz, text, boolean) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.link_update_remove(text, uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.link_updates_list(text) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.link_updates_seen(text) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.link_update_save(text, uuid, text, text, text, timestamptz, text, boolean) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.link_update_remove(text, uuid) TO anon, authenticated;
