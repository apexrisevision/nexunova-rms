-- 20261218c: every price change keeps a trail of who asked and who approved.
-- project_price_revisions gains requested_by, approved_by and batch_id (one decision = one batch,
-- one row per floor/zone rate with old rate, new rate, change %, units, value before/after).
-- Per-unit rows keep going to unit_price_changes through the Awami price lock.
-- Applied 18-Dec-2026 as version 20261218065602 under the name 20261218a_price_revision_trail_who_asked
-- (the file is 20261218c because 20261218a/b were already taken). Approved by Rashid Manzoor (CFO).
alter table public.project_price_revisions
  add column if not exists requested_by text,
  add column if not exists approved_by  text,
  add column if not exists batch_id     uuid;
comment on column public.project_price_revisions.requested_by is 'Who asked for this price change (e.g. Syed Yousaf Shah)';
comment on column public.project_price_revisions.approved_by  is 'Who approved it in the system (price lock: Rashid)';
comment on column public.project_price_revisions.batch_id     is 'Groups the rows of one decision (one row per floor/zone rate)';
