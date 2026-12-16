-- Standard 6.1 §3.6 and §3.3 (thread C, DL-3350..3352). Tier C card TC-P9M613-04.
--
--   1. Location ID: 1 to 15 characters of A-Z, 0-9, hyphen and dot, with at least one letter or
--      digit, whatever ID format the company chose (DL-3350). Every stored ID (2 to 10 letters and
--      digits) already fits, so nothing is renumbered. New IDs still fill themselves in the
--      company's format; the format no longer limits what the Super Admin may type.
--   2. Contact email is required (§3.3): locations saved before 11 Dec 2026 without one get the
--      company's support email, else the Super Admin's email (DL-3351). Only empty emails are
--      filled; none is changed. The save already refuses an empty email and the trigger refuses
--      removing one, so it stays filled.
-- Database names stay branch (Ibrahim's answer 2).

-- 1. Location ID shape.
create or replace function app.branch_code_fits(p_format text, p_code text) returns boolean
language sql immutable
set search_path = ''
as $$
  select p_code ~ '^[A-Z0-9.-]{1,15}$' and p_code ~ '[A-Z0-9]'
$$;

comment on function app.branch_code_fits(text, text) is
  'True when the location ID has the standard 6.1 §3.6 shape: 1 to 15 of A-Z 0-9 - . with a letter or digit. The format argument only chooses how new IDs fill themselves (DL-3350).';

alter table public.branches drop constraint if exists branches_code_shape;
alter table public.branches
  add constraint branches_code_shape check (branch_code ~ '^[A-Z0-9.-]{1,15}$' and branch_code ~ '[A-Z0-9]');

-- 2. Fill empty contact emails (old rows only). The update changes no other column; the branch
-- triggers see only the email change.
update public.branches b
   set contact_email = coalesce(
         (select ts.support_email from public.tenant_settings ts where ts.tenant_id = b.tenant_id),
         (select lower(s.email) from public.staff_profiles s
            join public.roles r on r.id = s.role_id
           where s.tenant_id = b.tenant_id and r.base_key = 'owner' and r.is_built_in
             and s.status <> 'disabled' and s.email is not null
           order by s.created_at limit 1))
 where b.contact_email is null;
