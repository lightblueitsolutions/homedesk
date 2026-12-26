-- Standard 6.1 section 12.6, phone numbers masked on screen (DL-3470 to DL-3472). Tier C:
-- database schema and compliance data. See docs/tier-c/p10-m126-phone-mask.md (TC-P10M126-01).
--
--   1. "Hide phone numbers on screen" is a company setting, on or off, off for every company until
--      its Owner switches it on (Ibrahim's answer 8). When on, staff screens show only the last four
--      digits; tapping to call still dials the full number. Nothing stored changes.
--   2. The screen display door set_company_display takes it too. Each switch is optional, so a
--      screen that changes one leaves the other as it is. Owner only, runs as the person, audited
--      by the tenant_settings activity trigger.

alter table public.tenant_settings
  add column mask_phones boolean not null default false;

comment on column public.tenant_settings.mask_phones is
  'Standard 6.1 section 12.6: staff screens show phone numbers as their last four digits. '
  'Tap-to-call still dials the full number. Off by default.';

-- One door, now with both switches. Dropped and made again: the one-time-key door needs exactly
-- one function of this name.
drop function public.set_company_display(boolean);

create function public.set_company_display(
  p_clock_show_date boolean default null,
  p_mask_phones boolean default null
) returns void
language plpgsql volatile security invoker
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
begin
  if v_tenant is null or not app.is_owner() then
    raise exception 'Only the Owner changes company settings.' using errcode = '42501', hint = 'not_allowed';
  end if;
  if p_clock_show_date is null and p_mask_phones is null then
    raise exception 'Choose on or off.' using errcode = '22023', hint = 'value_invalid';
  end if;
  -- As the person: row level security lets only the Owner of this company change the row.
  update public.tenant_settings
  set clock_show_date = coalesce(p_clock_show_date, clock_show_date),
      mask_phones = coalesce(p_mask_phones, mask_phones)
  where tenant_id = v_tenant
    and (clock_show_date, mask_phones) is distinct from
        (coalesce(p_clock_show_date, clock_show_date), coalesce(p_mask_phones, mask_phones));
end;
$$;

comment on function public.set_company_display(boolean, boolean) is
  'Owner only: the company''s screen display switches (standard 9.4 clock date, 12.6 phone masking). '
  'A switch left out stays as it is. Runs as the person.';

revoke execute on function public.set_company_display(boolean, boolean) from public, anon;
grant execute on function public.set_company_display(boolean, boolean) to authenticated, service_role;
