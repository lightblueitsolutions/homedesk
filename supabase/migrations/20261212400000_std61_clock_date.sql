-- Standard 6.1 section 9.4, the live clock (DL-3400 to DL-3403). Tier C: database schema.
-- See docs/tier-c/p10-m94-clock-date.md for the plain-language review card (TC-P10M94-01).
--
--   1. "Show the date beside the clock" is a company setting, on or off (standard 9.4). The
--      standard's default is off: new companies start with it off. Every company that exists today
--      keeps the date it sees now (on) until its Owner switches it off (DL-3401: no change for
--      existing companies without their say).
--   2. One small door for the company's screen display switches, set_company_display, so this
--      switch does not rewrite the big company-settings save that other work also changes
--      (DL-3402). Owner only, like the rest of company settings. The tenant_settings activity
--      trigger records every change in the audit trail.
--   3. The door is added to the one-time-key list (standard 1.3) by appending to whatever list is
--      live, so it keeps every name other work has added (DL-3403).

-- ---------------------------------------------------------------------------
-- 1. The setting
-- ---------------------------------------------------------------------------

alter table public.tenant_settings
  add column clock_show_date boolean not null default true;

-- Existing companies now hold true (their current screen). From here, new companies start off.
alter table public.tenant_settings alter column clock_show_date set default false;

comment on column public.tenant_settings.clock_show_date is
  'Standard 9.4: show the date beside the top-bar clock. Default off for new companies; companies '
  'that existed on 12 Dec 2026 kept it on (they always saw the date).';

-- ---------------------------------------------------------------------------
-- 2. The door
-- ---------------------------------------------------------------------------

create or replace function public.set_company_display(p_clock_show_date boolean) returns void
language plpgsql volatile security invoker
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
begin
  if v_tenant is null or not app.is_owner() then
    raise exception 'Only the Owner changes company settings.' using errcode = '42501', hint = 'not_allowed';
  end if;
  if p_clock_show_date is null then
    raise exception 'Choose on or off.' using errcode = '22023', hint = 'value_invalid';
  end if;
  -- As the person: row level security lets only the Owner of this company change the row.
  update public.tenant_settings
  set clock_show_date = p_clock_show_date
  where tenant_id = v_tenant
    and clock_show_date is distinct from p_clock_show_date;
end;
$$;

comment on function public.set_company_display(boolean) is
  'Owner only: the company''s screen display switches (standard 9.4 clock date). Runs as the person.';

revoke execute on function public.set_company_display(boolean) from public, anon;
grant execute on function public.set_company_display(boolean) to authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 3. One-time key list: append, keeping every name already there
-- ---------------------------------------------------------------------------

do $do$
declare
  v_list text[] := app.request_key_rpc_functions();
begin
  if not ('set_company_display' = any (v_list)) then
    v_list := v_list || 'set_company_display'::text;
    execute format(
      'create or replace function app.request_key_rpc_functions() returns text[] '
      'language sql immutable set search_path = '''' as $f$ select %L::text[] $f$',
      v_list);
  end if;
end;
$do$;
