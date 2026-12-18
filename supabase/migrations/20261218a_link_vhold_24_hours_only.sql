-- APPLIED 2026-12-18 as version 20261218061023, AS WRITTEN HERE. Its public_choice step (Reserve and Sold off the
-- link) was NOT what Rashid wanted; 20261218b puts them back. V.Hold 24 hours stays.
-- 20261218a: the reservation link asks for ONE thing only: a V.Hold for 24 hours. No Reserve or Sold choice, no
-- 1/3/7-day or custom duration.
-- A new column, category_unit_statuses.link_days, fixes the duration a public link may ask for that status;
-- the link page shows it as fixed (no 1/3/7 chips) and submit_availability_request(s) store exactly that,
-- whatever a caller posts. hold_days (the desk's own default) is not touched, so the Reserve Desk is unchanged.
-- The 24 hours run from the moment the hold is approved on the desk (reserve_unit_desk: now() + 1 day).

ALTER TABLE public.category_unit_statuses ADD COLUMN IF NOT EXISTS link_days integer
  CHECK (link_days IS NULL OR link_days BETWEEN 1 AND 90);
COMMENT ON COLUMN public.category_unit_statuses.link_days IS
  'Fixed number of days a public reservation link asks for with this status (20261218a). NULL = the dealer picks.';

UPDATE public.category_unit_statuses SET link_days = 1
 WHERE project_id = '59ded55b-9bc2-45b2-a372-49fc31807fa9' AND id = '2409141f-c90b-45c0-ae48-a6338d115fe6' AND status_name = 'V.Hold';
UPDATE public.category_unit_statuses SET public_choice = false
 WHERE project_id = '59ded55b-9bc2-45b2-a372-49fc31807fa9'
   AND id IN ('b15fdc01-0ab9-495a-ae0a-157eeba8543e', '14ad40c0-70e5-4833-803f-2e0caac0c2d0');   -- Reserved, Sold - Entry Pending
CREATE OR REPLACE FUNCTION public.get_public_availability(p_token text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v_link public.availability_links; v_choices jsonb; v_out jsonb; v_floors jsonb;
        v_units text[]; v_unit text; v_lapsing jsonb;
BEGIN
  SELECT * INTO v_link FROM public.availability_links
   WHERE token_hash = public._availability_token_hash(p_token)
     AND NOT revoked AND (expires_at IS NULL OR expires_at > now());
  -- missing, revoked and expired answer identically: probing teaches nothing
  IF NOT FOUND THEN RETURN jsonb_build_object('success', false, 'error', 'not_available'); END IF;

  UPDATE public.availability_links
     SET views = views + 1, last_viewed_at = now()
   WHERE id = v_link.id;

  /* ONE UNIT OF MEASURE, OR NONE.
     area_unit is sent once for the whole project rather than on every unit —
     1,467 copies of 'sqft' is 20 KB of nothing. That is only safe while the
     project really does have one. If it ever has two, this raises: a page that
     labels half its units in the wrong unit is worse than a page that does not
     load, and the person who mixed them needs to hear about it. */
  SELECT array_agg(DISTINCT COALESCE(u.area_unit, 'sqft'))
    INTO v_units
    FROM public.units u
   WHERE u.project_id = v_link.project_id
     AND public._map_unit_state(u.id) <> 'retired';

  IF v_units IS NOT NULL AND array_length(v_units, 1) > 1 THEN
    RAISE EXCEPTION
      'project % mixes area units (%) — the public availability page cannot label them',
      v_link.project_id, array_to_string(v_units, ', ')
      USING ERRCODE = 'data_exception';
  END IF;
  v_unit := COALESCE(v_units[1], 'sqft');

  SELECT jsonb_agg(f ORDER BY (f->>'floor_no')::int, f->>'floor_label') INTO v_floors
  FROM (
    SELECT jsonb_build_object(
             'floor_no', u.floor_no,
             'floor_label', COALESCE(u.floor_label, '—'),
             /* Counted here so the browser never walks 1,467 rows to put a
                number on a floor chip. */
             'available', count(*) FILTER (WHERE st.state = 'available'
                                             AND COALESCE(cs.is_available,false)),
             'total',     count(*),
             'units', jsonb_agg(jsonb_build_object(
                        'n', u.unit_no,
                        /* TWO states, and neither of them says who has it.
                           reserved and sold are the same answer to a dealer:
                           you cannot have this one. */
                        /* BOTH halves. st.state is "nobody has bought or held
                           it"; is_available is "the desk will let it be
                           booked". Offering a unit that answers yes to the
                           first and no to the second is a request that cannot
                           be approved. */
                        's', CASE WHEN st.state = 'available' AND COALESCE(cs.is_available,false)
                                  THEN 'available' ELSE 'not_available' END,
                        'a', u.area,
                        /* WHAT THE THING IS. The plan prints "SHOP" under the
                           number and a dealer reads the two together; the list
                           can say it in full. Public either way — a type is on
                           the printed sheet the office hands out. */
                        't', ut.type_name
                      )
                      /* WHAT KIND OF HOLD, AND ON WHOSE WORD — see the
                         migration this came from. Nothing is added to a unit
                         that is free: a dealer reading the wire learns only
                         about the ones already gone. */
                      || CASE WHEN st.state = 'available' AND COALESCE(cs.is_available,false)
                              THEN '{}'::jsonb
                              ELSE jsonb_strip_nulls(jsonb_build_object(
                                     'k', CASE WHEN COALESCE(cs.is_available, true)
                                               THEN CASE st.state
                                                      WHEN 'sold'     THEN 'Sold'
                                                      WHEN 'reserved' THEN 'Reserved'
                                                      ELSE 'Not available' END
                                               ELSE COALESCE(NULLIF(TRIM(cs.public_label), ''),
                                                             cs.status_name) END,
                                     'w', NULLIF(TRIM(rq.requested_by_name), ''),
                                     /* 20261005b: TOKEN RECEIVED, as a bare yes. Only on a unit
                                        that is already gone, and only when its standing hold
                                        records a received token with an amount -- the same test
                                        the Directors' Room Token Received report uses. Never the
                                        amount, the buyer or the voucher. */
                                     'r', CASE WHEN rq.token_received AND COALESCE(rq.token_amount, 0) > 0
                                               THEN true END))
                         END
                      || CASE WHEN (SELECT p2.public_show_price
                                        FROM public.projects p2
                                       WHERE p2.id = v_link.project_id)
                                THEN jsonb_build_object('v', u.base_price)
                                ELSE '{}'::jsonb END
                      /* Unit-wise, not alphabetical. A plain ORDER BY unit_no
                         puts SF-100 immediately after SF-10, so a dealer
                         scanning for SF-15 walks through a hundred others to
                         reach it. Read every digit in the code as one number and
                         fall back to the code for ties, which is the same rule
                         the daybook uses — they must not disagree about the
                         order of the same building. */
                      ORDER BY COALESCE(NULLIF(regexp_replace(u.unit_no, '[^0-9]', '', 'g'),'')::bigint, 0),
                               u.unit_no)
           ) AS f
      FROM public.units u
      LEFT JOIN public.category_unit_statuses cs ON cs.id = u.status_id
      LEFT JOIN public.category_unit_types ut ON ut.id = u.unit_type_id
      LEFT JOIN LATERAL (
        SELECT r.requested_by_name, r.token_received, r.token_amount
          FROM public.reservations r
         WHERE r.unit_id = u.id
           AND r.status = 'active'
         ORDER BY r.created_at DESC
         LIMIT 1
      ) rq ON true
      CROSS JOIN LATERAL (SELECT public._map_unit_state(u.id) AS state) st
     WHERE u.project_id = v_link.project_id
       AND st.state <> 'retired'
     GROUP BY u.floor_no, COALESCE(u.floor_label, '—')
  ) q;

  /* WHAT A DEALER MAY ASK FOR, decided by the tenant and not by the browser.
     Only statuses this project has flagged public_choice, which in turn can
     only be set on something the desk can actually apply (a nature). The
     label is the tenant's public wording: "Sold - Entry Pending" is our
     bookkeeping and "Sold" is what a dealer means.

     A permanent choice carries no days, and the page must not offer any. */
  SELECT COALESCE(jsonb_agg(jsonb_build_object(
           'id', q.id,
           'label', COALESCE(NULLIF(TRIM(q.public_label),''), q.status_name),
           'nature', q.nature,
           'days', q.hold_days,
           'link_days', q.link_days)   -- 20261218a: a fixed duration on the link (V.Hold = 1 = 24 hours)
         ORDER BY q.sort_order), '[]'::jsonb)
    INTO v_choices
    FROM public.category_unit_statuses q
   WHERE q.project_id = v_link.project_id
     AND q.is_active
     AND NOT q.is_available
     AND q.nature IS NOT NULL
     AND q.public_choice;

  /* WHAT LAPSES IN THE NEXT TWO DAYS. Rashid: "jo unit release honay wala ho
     2 din jis mai reh jain wo ... dashboard pe batana shuru ho jai" -- so the
     person whose word a hold is on hears it is about to go back on the shelf
     while there is still time to turn it into a sale.

     Its own list, NOT a key on the unit: the unit keys are locked at
     a,k,n,s,t,v,w. Three facts per hold -- the unit, on whose word (the same
     requested_by_name the unit already carries as w) and when it lapses.
     Only holds with a date: a permanent tag has expiry_date NULL and never
     lapses, so it is left out on purpose. Rows already past are left out
     too; the cron retires them. */
  SELECT COALESCE(jsonb_agg(jsonb_build_object(
           'n', x.unit_no,
           'w', NULLIF(TRIM(x.requested_by_name), ''),
           'x', x.expiry_date)
         ORDER BY x.expiry_date,
                  COALESCE(NULLIF(regexp_replace(x.unit_no, '[^0-9]', '', 'g'),'')::bigint, 0),
                  x.unit_no), '[]'::jsonb)
    INTO v_lapsing
    FROM (
      SELECT DISTINCT ON (u.id) u.unit_no, r.requested_by_name, r.expiry_date
        FROM public.reservations r
        JOIN public.units u ON u.id = r.unit_id
       WHERE u.project_id = v_link.project_id
         AND r.status = 'active'
         AND r.expiry_date IS NOT NULL
         AND r.expiry_date >  now()
         AND r.expiry_date <= now() + interval '2 days'
       ORDER BY u.id, r.created_at DESC
    ) x;

  SELECT jsonb_build_object(
    'success', true,
    'project', pr.project_name,
    'company', COALESCE(c.display_name, c.company_name),
    'area_unit', v_unit,
    'show_price', COALESCE(pr.public_show_price, false),
    'floors',  COALESCE(v_floors, '[]'::jsonb),
    'choices', COALESCE(v_choices, '[]'::jsonb),
    'lapsing', COALESCE(v_lapsing, '[]'::jsonb)
  ) INTO v_out
  FROM public.projects pr
  JOIN public.companies c ON c.id = pr.company_id
  WHERE pr.id = v_link.project_id;

  RETURN v_out;
END $function$;

CREATE OR REPLACE FUNCTION public.submit_availability_request(p_token text, p_unit_no text, p_days integer DEFAULT 7, p_name text DEFAULT NULL::text, p_status_id uuid DEFAULT NULL::uuid, p_phone text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v_link public.availability_links; v_unit public.units;
        v_days int; v_ref text; v_id uuid; v_pending int; v_hour int; v_state text;
        v_tag public.category_unit_statuses;
BEGIN
  PERFORM public._rms_actor(COALESCE(NULLIF(btrim(COALESCE(p_name, '')), ''), 'Dealer on the link'), 'link');  -- 20261004a: who did it, for the unit trail
  SELECT * INTO v_link FROM public.availability_links
   WHERE token_hash = public._availability_token_hash(p_token)
     AND NOT revoked AND (expires_at IS NULL OR expires_at > now());
  -- the same flat answer the read side gives: a probe learns nothing
  IF NOT FOUND THEN RETURN jsonb_build_object('success', false, 'error', 'not_available'); END IF;

  IF NULLIF(TRIM(COALESCE(p_name, '')), '') IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'name_required',
      'message', 'Please enter your name.'); END IF;
  IF public._normalize_pk_mobile(p_phone) IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'phone_required',
      'message', 'Please enter your 11-digit mobile number, e.g. 03001234567.'); END IF;

  /* ANY NUMBER OF DAYS, clamped to the same 1..90 the desk itself allows.
     This used to be a 1/3/7 whitelist, on the reasoning that nothing longer
     should reach the desk from a public page. That was the wrong place to hold
     the line: a dealer asking for 30 days is not a booking, it is a request
     that Rashid reads and answers. The gate is his tap, not this CASE — and a
     silent rewrite of 12 to 7 would have put a number in his queue that nobody
     asked for. Out of range is clamped, never discarded. */
  v_days := GREATEST(1, LEAST(90, COALESCE(p_days, 7)));

  /* Retire what nobody is going to action, so the queue cap measures a real
     backlog rather than a graveyard. */
  UPDATE public.availability_requests
     SET status = 'expired'
   WHERE link_id = v_link.id AND status = 'pending'
     AND created_at < now() - interval '48 hours';

  SELECT count(*) INTO v_pending FROM public.availability_requests
   WHERE link_id = v_link.id AND status = 'pending';
  IF v_pending >= 50 THEN
    RETURN jsonb_build_object('success', false, 'error', 'queue_full',
      'message', 'There are already 50 requests waiting on this link. Please try again once some are answered.');
  END IF;

  SELECT count(*) INTO v_hour FROM public.availability_requests
   WHERE link_id = v_link.id AND created_at > now() - interval '1 hour';
  IF v_hour >= 200 THEN
    RETURN jsonb_build_object('success', false, 'error', 'too_many',
      'message', 'Too many requests from this link in the last hour. Please try again shortly.');
  END IF;

  /* BY NUMBER, INSIDE THIS LINK'S OWN PROJECT. No unit id crosses the wire, so
     a caller cannot name a unit in another tower — the same reason the desk
     stopped resolving unit numbers across an umbrella group. */
  SELECT * INTO v_unit FROM public.units
   WHERE project_id = v_link.project_id
     AND upper(unit_no) = upper(TRIM(COALESCE(p_unit_no, '')))
   LIMIT 1;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('success', false, 'error', 'unit_not_found'); END IF;

  /* The same question the desk will ask when Approve is tapped, asked here
     while the dealer is still looking at the screen. A request accepted for a
     unit reserve_unit_desk would refuse is a promise nobody can keep. */
  IF NOT public._public_unit_is_free(v_unit.id) THEN
    RETURN jsonb_build_object('success', false, 'error', 'unit_unavailable',
      'message', 'That unit is no longer available.');
  END IF;

  /* THE DEALER'S ASK, RE-DERIVED HERE RATHER THAN TRUSTED.
     The page was handed a list; a caller can post any uuid. This accepts only
     a status this project has published, and a permanent one takes no days —
     the number is dropped rather than stored and quietly ignored later.

     It is an ASK, not a decision. Nothing is applied until a director taps
     Approve, which is why a public link may carry it at all. */
  IF p_status_id IS NOT NULL THEN
    SELECT * INTO v_tag FROM public.category_unit_statuses
     WHERE id = p_status_id
       AND project_id = v_link.project_id
       AND is_active AND NOT is_available
       AND nature IS NOT NULL
       AND public_choice;
    IF NOT FOUND THEN
      RETURN jsonb_build_object('success', false, 'error', 'bad_choice',
        'message', 'That is not something this link can ask for.'); END IF;
    IF v_tag.nature = 'permanent' THEN v_days := NULL;
    -- 20261218a: a status with a fixed link duration takes exactly that, whatever was posted (V.Hold: 24 hours)
    ELSIF v_tag.link_days IS NOT NULL THEN v_days := v_tag.link_days; END IF;
  END IF;

  v_ref := public._request_ref();
  BEGIN
    INSERT INTO public.availability_requests
      (link_id, company_id, project_id, unit_id, unit_no, days, requested_by_name, ref,
       asked_status_id, requested_by_phone)
    VALUES (v_link.id, v_link.company_id, v_link.project_id, v_unit.id, v_unit.unit_no,
            v_days, NULLIF(TRIM(COALESCE(p_name, '')), ''), v_ref, v_tag.id, public._normalize_pk_mobile(p_phone))
    RETURNING id INTO v_id;
  EXCEPTION WHEN unique_violation THEN
    -- somebody already asked for this one; hand back the ref that exists rather
    -- than a failure, because from the dealer's side the request IS in
    SELECT ref INTO v_ref FROM public.availability_requests
     WHERE unit_id = v_unit.id AND status = 'pending';
    RETURN jsonb_build_object('success', true, 'ref', v_ref, 'already', true,
      'message', 'A request for this unit is already waiting.');
  END;

  RETURN jsonb_build_object('success', true, 'ref', v_ref, 'unit_no', v_unit.unit_no,
                            'days', v_days,
                            'asked', COALESCE(NULLIF(TRIM(v_tag.public_label),''), v_tag.status_name));
END $function$;
