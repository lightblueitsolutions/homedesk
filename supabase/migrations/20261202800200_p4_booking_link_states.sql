-- Phase 4 follow-up for the booking link (Phase 3 step 9, PR 71), which landed before Phase 4.
--   * DL-1521: a public link of a paused company (suspended, scheduled for removal, removed) answers
--     not_found, the same as a wrong link. app.booking_link_for now gives no link for a paused company
--     (without counting a wrong-code miss, as the code was right), and app.booking_link_open is false for
--     it, so sessions opened before the pause stop working too. Read-only companies keep their link.
--   * DL-1517: appointment slots follow the Appointments add-on (app.module_on(tenant, 'appointments')),
--     on top of the company's own Appointments setting.

create or replace function app.booking_link_for(p_code text, p_ip inet) returns public.booking_links
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_link public.booking_links;
begin
  if app.booking_ip_blocked(p_ip) then
    return null;
  end if;
  if p_code is not null and p_code ~ '^[A-Za-z0-9_-]{16,64}$' then
    select * into v_link from public.booking_links l where l.link_code = p_code;
  end if;
  if v_link.id is null then
    perform app.booking_note('miss', p_ip, null);
    return v_link;
  end if;
  if app.tenant_paused(v_link.tenant_id) then
    return null;
  end if;
  return v_link;
end;
$$;

create or replace function app.booking_link_open(p_link public.booking_links) returns boolean
language sql stable security definer
set search_path = ''
as $$
  select p_link.id is not null and p_link.is_on
     and not app.tenant_paused(p_link.tenant_id)
     and coalesce((select ts.is_booking_link_on from public.tenant_settings ts where ts.tenant_id = p_link.tenant_id), false)
     and exists (select 1 from public.branches b where b.tenant_id = p_link.tenant_id and b.id = p_link.branch_id and b.is_active)
$$;

create or replace function app.booking_slot_settings(p_tenant_id uuid, p_branch_id uuid, p_workspace_id uuid)
returns public.appointment_settings
language sql stable security definer
set search_path = ''
as $$
  select a.* from public.appointment_settings a
  where a.tenant_id = p_tenant_id and a.branch_id = p_branch_id and a.workspace_id = p_workspace_id and a.is_slots_on
    -- A signed-in user reads only their own company (review S3 of PR 71); the server's own calls pass.
    and (app.current_tenant_id() is null or a.tenant_id = app.current_tenant_id())
    and coalesce((select ts.is_appointments_on from public.tenant_settings ts where ts.tenant_id = p_tenant_id), false)
    and app.module_on(p_tenant_id, 'appointments')
$$;
