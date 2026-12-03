-- Everyone's left menu starts light (Ibrahim chose "Everyone starts light" on the decision card in
-- the approved-look thread, 3 Dec 2026, card cmsg_018iPxArNKZrka8CPzWioQG11S6CTd1xN9uPC4ZJWqj53N;
-- DL-2007, Tier C card TC-P3M43-01).
--
-- 1. New people start on the light menu.
-- 2. Everyone already on the dark menu moves to light once. Each person can still pick dark on
--    My profile through public.set_my_rail_tone, unchanged. The change runs as the database
--    owner, so the own-choice guard (app.tg_staff_profiles_own_choices) lets it through, and the
--    activity log records one row per person changed, as for any profile update.

alter table public.staff_profiles alter column rail_tone set default 'light';
comment on column public.staff_profiles.rail_tone is
  'The person''s own left menu colour: light (default since 3 Dec 2026, DL-2007) or dark.';

update public.staff_profiles set rail_tone = 'light' where rail_tone = 'dark';
