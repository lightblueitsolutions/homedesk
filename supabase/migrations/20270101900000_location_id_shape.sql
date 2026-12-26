-- Location IDs of 1 to 15 characters (standard 6.1 §3.6, DL-3350, DL-5259). Tier C card TC-P9M613-04.
--
-- A location ID is 1 to 15 capital letters, digits, hyphens and dots, and starts with a letter or a
-- digit, whatever ID format the company chose. The format now only decides how an ID that is left
-- empty fills itself, and no screen changes it any more. Every ID of today (2 to 10 letters and digits) fits already: no row changes.

create or replace function app.branch_code_fits(p_format text, p_code text) returns boolean
language sql immutable
set search_path = ''
as $$
  select p_code ~ '^[A-Z0-9][A-Z0-9.-]{0,14}$'
$$;
comment on function app.branch_code_fits(text, text) is
  'True when the location ID has the standard 6.1 §3.6 shape: 1 to 15 of A-Z 0-9 - . starting with a letter or digit. The format argument only chooses how an empty ID fills itself (DL-3350).';

alter table public.branches drop constraint branches_code_shape;
alter table public.branches
  add constraint branches_code_shape check (branch_code ~ '^[A-Z0-9][A-Z0-9.-]{0,14}$');
