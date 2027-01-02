-- A short name for a location, where space is tight (standard 3.3, DL-5864). No stored row changes: a location saved
-- before has none and goes by the first 15 characters of its name until somebody gives it one.
-- A long read must not make every page wait behind this: rather fail and go again.
set local lock_timeout = '5s';

alter table public.branches add column short_name text
  constraint branches_short_name_check check (short_name = btrim(short_name) and char_length(short_name) between 1 and 15);
create unique index branches_tenant_short_name_key on public.branches (tenant_id, lower(short_name));
comment on column public.branches.short_name is 'Shown where space is tight, 1 to 15 characters. Null for a location saved before 27 Dec 2026: read with app.branch_short_name.';

-- The one rule for the short name a location goes by. src/core/branch/names.ts has the same for the screens.
create function app.branch_short_name(p_short_name text, p_name text) returns text
language sql immutable
set search_path = ''
as $$ select coalesce(p_short_name, btrim(left(btrim(p_name), 15))) $$;
revoke all on function app.branch_short_name(text, text) from public, anon, authenticated;

create function app.tg_branches_short_name() returns trigger
language plpgsql security definer
set search_path = ''
as $$
declare
  v_start text;
  v_count integer := 1;
begin
  new.short_name := nullif(btrim(new.short_name), '');
  if new.short_name is null and tg_op = 'UPDATE' then
    if old.short_name is not null then
      raise exception 'A location''s short name can be changed but not removed.' using errcode = '23514';
    end if;
    return new;
  end if;
  if new.short_name is null then
    -- Two locations added at the same moment cannot take the same one; the same lock as for their IDs.
    perform pg_advisory_xact_lock(hashtext('branch_code'), hashtext(new.tenant_id::text));
    v_start := app.branch_short_name(null, new.name);
    new.short_name := v_start;
    while exists (select 1 from public.branches b where b.tenant_id = new.tenant_id and b.id <> new.id
                  and lower(app.branch_short_name(b.short_name, b.name)) = lower(new.short_name)) loop
      v_count := v_count + 1;
      new.short_name := btrim(left(v_start, 14 - char_length(v_count::text))) || ' ' || v_count;
    end loop;
  end if;
  return new;
end;
$$;
revoke all on function app.tg_branches_short_name() from public, anon, authenticated;
-- After branches_std_fields, which refuses a row for another company before anything of that company is read.
create trigger branches_t_short_name before insert or update of short_name on public.branches
  for each row execute function app.tg_branches_short_name();

-- The location form (the live text with these pieces changed, so later changes to the function stay).
create or replace function pg_temp.swap(p_function regprocedure, p_from text, p_to text) returns void language plpgsql as $$
declare v_def text := pg_get_functiondef(p_function);
begin
  if (length(v_def) - length(replace(v_def, p_from, ''))) <> length(p_from) then
    raise exception 'short name: % does not have "%" exactly once', p_function, p_from;
  end if;
  execute replace(v_def, p_from, p_to);
end;
$$;
select pg_temp.swap('app.admin_save_branch_std(jsonb)', '  v_format text;
begin', '  v_format text;
  v_short  text := app.admin_text(p, ''short_name'');
  v_was    text := (select b.name from public.branches b where b.id = nullif(p ->> ''branch_id'', '''')::uuid and b.tenant_id = v_tenant);
begin');
select pg_temp.swap('app.admin_save_branch_std(jsonb)', 'if (v_code is not null and v_code is distinct from v_old.branch_code)',
  'if (v_code is not null and v_code is distinct from v_old.branch_code)
       or (v_short is not null and v_short is distinct from app.branch_short_name(v_old.short_name, coalesce(v_was, v_old.name)))');
select pg_temp.swap('app.admin_save_branch_std(jsonb)', '  -- The head is checked only when it changes,', '  -- A location of before has none: the form sends the name it goes by, which stays unstored (another may start the same).
  -- When its name changes in the same save, that is the start of the name it had.
  if v_old.short_name is null and v_short in (app.branch_short_name(null, v_old.name), app.branch_short_name(null, v_was)) then
    v_short := null;
  end if;
  -- Empty, or a page of before that does not send it: the location keeps the one it goes by.
  if v_short is null then
    v_short := v_old.short_name;
  elsif char_length(v_short) > 15 then
    perform app.admin_fail(''short_name_invalid'', ''Give a short name of 1 to 15 characters.'');
  elsif exists (select 1 from public.branches b where b.tenant_id = v_tenant and b.id <> v_id
                and lower(app.branch_short_name(b.short_name, b.name)) = lower(v_short)) then
    perform app.admin_fail(''short_name_taken'', ''Another location has that short name.'');
  end if;
  -- The head is checked only when it changes,');
select pg_temp.swap('app.admin_save_branch_std(jsonb)', 'set branch_code = v_code, contact_email = v_email, head_staff_id = v_head',
  'set branch_code = v_code, contact_email = v_email, head_staff_id = v_head, short_name = v_short');
select pg_temp.swap('app.admin_save_branch_std(jsonb)', 'and (branch_code, contact_email, head_staff_id) is distinct from (v_code, v_email, v_head)',
  'and (branch_code, contact_email, head_staff_id, short_name) is distinct from (v_code, v_email, v_head, v_short)');
drop function pg_temp.swap(regprocedure, text, text);
