-- P1-M2 settings 2/2: row level security and grants for the settings tables.
-- Tier C (tenant separation, permissions). Nothing here can be deleted by any user.
--
-- Reads:  stages, custom fields, Quick Entry, transport options and message templates are read by
--         all staff of the tenant (the front desk and field screens need them).
--         Vehicles and external drivers (phone numbers) need a dispatch, vehicle or settings permission.
-- Writes: "Manage settings" for stages, fields, buttons, transport options, templates;
--         "Manage vehicles and external drivers" for vehicles and drivers, within visible branches.

alter table public.workspace_stages            enable row level security;
alter table public.workspace_custom_fields     enable row level security;
alter table public.quick_entry_buttons         enable row level security;
alter table public.quick_entry_button_branches enable row level security;
alter table public.transport_options           enable row level security;
alter table public.vehicles                    enable row level security;
alter table public.vehicle_branches            enable row level security;
alter table public.external_drivers            enable row level security;
alter table public.external_driver_branches    enable row level security;
alter table public.message_templates           enable row level security;

revoke all on public.workspace_stages, public.workspace_custom_fields, public.quick_entry_buttons,
  public.quick_entry_button_branches, public.transport_options, public.vehicles, public.vehicle_branches,
  public.external_drivers, public.external_driver_branches, public.message_templates
from anon, authenticated, public;

grant select, insert, update on public.workspace_stages, public.workspace_custom_fields, public.quick_entry_buttons,
  public.quick_entry_button_branches, public.transport_options, public.vehicles, public.vehicle_branches,
  public.external_drivers, public.external_driver_branches, public.message_templates
to authenticated;

grant all on public.workspace_stages, public.workspace_custom_fields, public.quick_entry_buttons,
  public.quick_entry_button_branches, public.transport_options, public.vehicles, public.vehicle_branches,
  public.external_drivers, public.external_driver_branches, public.message_templates
to service_role;

-- Can this user read vehicles and drivers?
create or replace function app.can_read_fleet() returns boolean
language sql stable
set search_path = ''
as $$
  select app.is_owner() or app.has_permission('field.manage_vehicles') or app.has_permission('jobs.dispatch')
      or app.has_permission('access.manage_settings');
$$;
revoke execute on function app.can_read_fleet() from public, anon;
grant execute on function app.can_read_fleet() to authenticated, service_role;

-- Settings tables: read by the tenant, write with Manage settings.
do $$
declare
  t text;
begin
  foreach t in array array['workspace_stages', 'workspace_custom_fields', 'quick_entry_buttons',
                           'quick_entry_button_branches', 'transport_options', 'message_templates'] loop
    execute format($f$create policy %1$s_select on public.%1$I for select to authenticated
      using (tenant_id = (select app.current_tenant_id()) or (select app.is_super_admin()))$f$, t);
    execute format($f$create policy %1$s_insert on public.%1$I for insert to authenticated
      with check ((tenant_id = (select app.current_tenant_id()) and (select app.has_permission('access.manage_settings')))
                  or (select app.is_super_admin()))$f$, t);
    execute format($f$create policy %1$s_update on public.%1$I for update to authenticated
      using ((tenant_id = (select app.current_tenant_id()) and (select app.has_permission('access.manage_settings')))
             or (select app.is_super_admin()))
      with check ((tenant_id = (select app.current_tenant_id()) and (select app.has_permission('access.manage_settings')))
                  or (select app.is_super_admin()))$f$, t);
  end loop;
end;
$$;

-- vehicles and external drivers: readable with a fleet permission; a manager sees those linked to
-- visible branches (or created by them); written with Manage vehicles.
create policy vehicles_select on public.vehicles for select to authenticated
  using ((tenant_id = (select app.current_tenant_id()) and (select app.can_read_fleet())
          and ((select app.is_owner()) or (select app.has_permission('access.all_branches'))
               or created_by = (select app.current_staff_id())
               or exists (select 1 from public.vehicle_branches vb
                          where vb.vehicle_id = vehicles.id and vb.is_enabled
                            and vb.branch_id = any ((select app.visible_branch_ids())::uuid[]))))
         or (select app.is_super_admin()));
create policy vehicles_insert on public.vehicles for insert to authenticated
  with check ((tenant_id = (select app.current_tenant_id()) and (select app.has_permission('field.manage_vehicles')))
              or (select app.is_super_admin()));
create policy vehicles_update on public.vehicles for update to authenticated
  using ((tenant_id = (select app.current_tenant_id()) and (select app.has_permission('field.manage_vehicles'))
          and ((select app.is_owner()) or (select app.has_permission('access.all_branches'))
               or created_by = (select app.current_staff_id())
               or exists (select 1 from public.vehicle_branches l
                          where l.vehicle_id = vehicles.id and l.is_enabled
                            and l.branch_id = any ((select app.visible_branch_ids())::uuid[]))))
         or (select app.is_super_admin()))
  with check ((tenant_id = (select app.current_tenant_id()) and (select app.has_permission('field.manage_vehicles'))
               and ((select app.is_owner()) or (select app.has_permission('access.all_branches'))
               or created_by = (select app.current_staff_id())
               or exists (select 1 from public.vehicle_branches l
                          where l.vehicle_id = vehicles.id and l.is_enabled
                            and l.branch_id = any ((select app.visible_branch_ids())::uuid[]))))
              or (select app.is_super_admin()));

create policy vehicle_branches_select on public.vehicle_branches for select to authenticated
  using ((tenant_id = (select app.current_tenant_id()) and (select app.can_read_fleet())
          and branch_id = any ((select app.visible_branch_ids())::uuid[]))
         or (select app.is_super_admin()));
create policy vehicle_branches_insert on public.vehicle_branches for insert to authenticated
  with check ((tenant_id = (select app.current_tenant_id()) and (select app.has_permission('field.manage_vehicles'))
               and branch_id = any ((select app.visible_branch_ids())::uuid[]))
              or (select app.is_super_admin()));
create policy vehicle_branches_update on public.vehicle_branches for update to authenticated
  using ((tenant_id = (select app.current_tenant_id()) and (select app.has_permission('field.manage_vehicles'))
          and branch_id = any ((select app.visible_branch_ids())::uuid[]))
         or (select app.is_super_admin()))
  with check ((tenant_id = (select app.current_tenant_id()) and (select app.has_permission('field.manage_vehicles'))
               and branch_id = any ((select app.visible_branch_ids())::uuid[]))
              or (select app.is_super_admin()));

create policy external_drivers_select on public.external_drivers for select to authenticated
  using ((tenant_id = (select app.current_tenant_id()) and (select app.can_read_fleet())
          and ((select app.is_owner()) or (select app.has_permission('access.all_branches'))
               or created_by = (select app.current_staff_id())
               or exists (select 1 from public.external_driver_branches db
                          where db.driver_id = external_drivers.id and db.is_enabled
                            and db.branch_id = any ((select app.visible_branch_ids())::uuid[]))))
         or (select app.is_super_admin()));
create policy external_drivers_insert on public.external_drivers for insert to authenticated
  with check ((tenant_id = (select app.current_tenant_id()) and (select app.has_permission('field.manage_vehicles')))
              or (select app.is_super_admin()));
create policy external_drivers_update on public.external_drivers for update to authenticated
  using ((tenant_id = (select app.current_tenant_id()) and (select app.has_permission('field.manage_vehicles'))
          and ((select app.is_owner()) or (select app.has_permission('access.all_branches'))
               or created_by = (select app.current_staff_id())
               or exists (select 1 from public.external_driver_branches l
                          where l.driver_id = external_drivers.id and l.is_enabled
                            and l.branch_id = any ((select app.visible_branch_ids())::uuid[]))))
         or (select app.is_super_admin()))
  with check ((tenant_id = (select app.current_tenant_id()) and (select app.has_permission('field.manage_vehicles'))
               and ((select app.is_owner()) or (select app.has_permission('access.all_branches'))
               or created_by = (select app.current_staff_id())
               or exists (select 1 from public.external_driver_branches l
                          where l.driver_id = external_drivers.id and l.is_enabled
                            and l.branch_id = any ((select app.visible_branch_ids())::uuid[]))))
              or (select app.is_super_admin()));

create policy external_driver_branches_select on public.external_driver_branches for select to authenticated
  using ((tenant_id = (select app.current_tenant_id()) and (select app.can_read_fleet())
          and branch_id = any ((select app.visible_branch_ids())::uuid[]))
         or (select app.is_super_admin()));
create policy external_driver_branches_insert on public.external_driver_branches for insert to authenticated
  with check ((tenant_id = (select app.current_tenant_id()) and (select app.has_permission('field.manage_vehicles'))
               and branch_id = any ((select app.visible_branch_ids())::uuid[]))
              or (select app.is_super_admin()));
create policy external_driver_branches_update on public.external_driver_branches for update to authenticated
  using ((tenant_id = (select app.current_tenant_id()) and (select app.has_permission('field.manage_vehicles'))
          and branch_id = any ((select app.visible_branch_ids())::uuid[]))
         or (select app.is_super_admin()))
  with check ((tenant_id = (select app.current_tenant_id()) and (select app.has_permission('field.manage_vehicles'))
               and branch_id = any ((select app.visible_branch_ids())::uuid[]))
              or (select app.is_super_admin()));
