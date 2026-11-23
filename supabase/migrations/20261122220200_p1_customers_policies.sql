-- P1 customers 3/4: row level security, grants and the private file bucket.
-- Tier C (tenant separation, permissions, compliance data). Playbook 10.1, 11.3.
--
-- Customers belong to the whole tenant, not to one branch (one customer per mobile per tenant,
-- Build Brief 3.6): a receptionist at any branch must find the existing customer. Who sees them is
-- decided by "View customers" (Phase 1 section 4.6): full, or only the customers of one's own jobs.
-- Nobody can delete any row: there is no delete right and no delete policy.

alter table public.pincode_centres    enable row level security;
alter table public.flag_types         enable row level security;
alter table public.customers          enable row level security;
alter table public.customer_addresses enable row level security;
alter table public.customer_notes     enable row level security;
alter table public.customer_flags     enable row level security;
alter table public.attachments        enable row level security;
alter table public.file_removals      enable row level security;

revoke all on public.pincode_centres, public.flag_types, public.customers, public.customer_addresses,
  public.customer_notes, public.customer_flags, public.attachments, public.file_removals
from anon, authenticated, public;

grant select on public.pincode_centres to authenticated;
grant select, insert, update on public.flag_types, public.customers, public.customer_addresses,
  public.customer_notes, public.customer_flags, public.attachments
to authenticated;
grant select on public.file_removals to authenticated;
grant all on public.pincode_centres, public.flag_types, public.customers, public.customer_addresses,
  public.customer_notes, public.customer_flags, public.attachments, public.file_removals
to service_role;

-- pincode_centres: shared reference, readable by every signed-in user, written only by the server.
create policy pincode_centres_select on public.pincode_centres for select to authenticated
  using (true);

-- flag_types: every staff member reads the tenant's flags; "Manage settings" maintains the list.
create policy flag_types_select on public.flag_types for select to authenticated
  using (tenant_id = (select app.current_tenant_id()) or (select app.is_super_admin()));
create policy flag_types_insert on public.flag_types for insert to authenticated
  with check ((tenant_id = (select app.current_tenant_id()) and (select app.has_permission('access.manage_settings')))
              or (select app.is_super_admin()));
create policy flag_types_update on public.flag_types for update to authenticated
  using ((tenant_id = (select app.current_tenant_id()) and (select app.has_permission('access.manage_settings')))
         or (select app.is_super_admin()))
  with check ((tenant_id = (select app.current_tenant_id()) and (select app.has_permission('access.manage_settings')))
              or (select app.is_super_admin()));

-- customers: seen with "View customers" (full), or own jobs' customers (own); added and edited with
-- "Edit customers".
create policy customers_select on public.customers for select to authenticated
  using ((tenant_id = (select app.current_tenant_id())
          and ((select app.permission_scope('customers.view')) = 'full'
               or id = any ((select app.own_customer_ids())::uuid[])))
         or (select app.is_super_admin()));
create policy customers_insert on public.customers for insert to authenticated
  with check ((tenant_id = (select app.current_tenant_id()) and (select app.permission_scope('customers.edit')) = 'full')
              or (select app.is_super_admin()));
create policy customers_update on public.customers for update to authenticated
  using ((tenant_id = (select app.current_tenant_id()) and (select app.permission_scope('customers.edit')) = 'full')
         or (select app.is_super_admin()))
  with check ((tenant_id = (select app.current_tenant_id()) and (select app.permission_scope('customers.edit')) = 'full')
              or (select app.is_super_admin()));

-- Child records follow the customer: seen by whoever sees the customer.
-- Addresses: added and edited with "Edit customers".
create policy customer_addresses_select on public.customer_addresses for select to authenticated
  using ((tenant_id = (select app.current_tenant_id()) and app.can_view_customer(customer_id))
         or (select app.is_super_admin()));
create policy customer_addresses_insert on public.customer_addresses for insert to authenticated
  with check ((tenant_id = (select app.current_tenant_id()) and (select app.permission_scope('customers.edit')) = 'full')
              or (select app.is_super_admin()));
create policy customer_addresses_update on public.customer_addresses for update to authenticated
  using ((tenant_id = (select app.current_tenant_id()) and (select app.permission_scope('customers.edit')) = 'full')
         or (select app.is_super_admin()))
  with check ((tenant_id = (select app.current_tenant_id()) and (select app.permission_scope('customers.edit')) = 'full')
              or (select app.is_super_admin()));

-- Notes: any staff who can see the customer adds; edits and deletes are limited by the guard
-- (author within 24 hours, Owner deletes).
create policy customer_notes_select on public.customer_notes for select to authenticated
  using ((tenant_id = (select app.current_tenant_id()) and app.can_view_customer(customer_id))
         or (select app.is_super_admin()));
create policy customer_notes_insert on public.customer_notes for insert to authenticated
  with check (tenant_id = (select app.current_tenant_id()) and app.can_view_customer(customer_id));
create policy customer_notes_update on public.customer_notes for update to authenticated
  using (tenant_id = (select app.current_tenant_id()) and app.can_view_customer(customer_id))
  with check (tenant_id = (select app.current_tenant_id()) and app.can_view_customer(customer_id));

-- Flags: anyone who can see the customer adds; removal is checked by the guard
-- ("Remove customer flags").
create policy customer_flags_select on public.customer_flags for select to authenticated
  using ((tenant_id = (select app.current_tenant_id()) and app.can_view_customer(customer_id))
         or (select app.is_super_admin()));
create policy customer_flags_insert on public.customer_flags for insert to authenticated
  with check (tenant_id = (select app.current_tenant_id()) and app.can_view_customer(customer_id));
create policy customer_flags_update on public.customer_flags for update to authenticated
  using (tenant_id = (select app.current_tenant_id()) and app.can_view_customer(customer_id))
  with check (tenant_id = (select app.current_tenant_id()) and app.can_view_customer(customer_id));

-- Attachments (customer photos): same as notes.
create policy attachments_select on public.attachments for select to authenticated
  using ((tenant_id = (select app.current_tenant_id()) and app.can_view_customer(customer_id))
         or (select app.is_super_admin()));
create policy attachments_insert on public.attachments for insert to authenticated
  with check (tenant_id = (select app.current_tenant_id()) and app.can_view_customer(customer_id));
create policy attachments_update on public.attachments for update to authenticated
  using (tenant_id = (select app.current_tenant_id()) and app.can_view_customer(customer_id))
  with check (tenant_id = (select app.current_tenant_id()) and app.can_view_customer(customer_id));

-- File removals: seen by whoever may remove personal details; written only by the database's own
-- reviewed functions (anonymise adds rows, confirm_file_removal updates them).
create policy file_removals_select on public.file_removals for select to authenticated
  using ((tenant_id = (select app.current_tenant_id()) and (select app.has_permission('customers.anonymise')))
         or (select app.is_super_admin()));

-- ---------------------------------------------------------------------------
-- Private file bucket (Playbook 10.1 item 5): files under <tenant_id>/<module>/…, policies check the
-- tenant, files are served only through signed links that expire (10 minutes, set by the server).
-- ---------------------------------------------------------------------------

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('attachments', 'attachments', false, 5242880,
        array['image/jpeg', 'image/png', 'image/webp', 'image/heic', 'application/pdf'])
on conflict (id) do update
  set public = false, file_size_limit = excluded.file_size_limit, allowed_mime_types = excluded.allowed_mime_types;

-- True when the signed-in user may read a file at this path of the attachments bucket.
-- Customer files: <tenant_id>/customers/<customer_id>/<file>, for users who may see that customer.
create or replace function app.can_use_attachment_path(p_name text) returns boolean
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_parts text[] := string_to_array(p_name, '/');
  v_customer uuid;
begin
  if cardinality(v_parts) <> 4 or p_name like '%..%' then
    return false;
  end if;
  if v_parts[1] is distinct from app.current_tenant_id()::text then
    return false;
  end if;
  if v_parts[2] = 'customers' then
    begin
      v_customer := v_parts[3]::uuid;
    exception when others then
      return false;
    end;
    return app.customer_status(app.current_tenant_id(), v_customer) is not null
       and app.can_view_customer(v_customer);
  end if;
  return false;
end;
$$;

comment on function app.can_use_attachment_path(text) is
  'True when the signed-in user may read this path in the attachments bucket (own tenant, visible customer).';

-- True when the signed-in user may upload a file to this path: the file record was added first,
-- by this user, is in use, and its customer is active (never into a removed customer's folder,
-- and never a file that nothing tracks).
create or replace function app.can_upload_attachment_path(p_name text) returns boolean
language sql stable security definer
set search_path = ''
as $$
  select app.can_use_attachment_path(p_name)
     and exists (
       select 1 from public.attachments a
       join public.customers c on c.tenant_id = a.tenant_id and c.id = a.customer_id
       where a.tenant_id = app.current_tenant_id() and a.storage_path = p_name
         and a.deleted_at is null and a.erased_at is null
         and a.created_by is not distinct from app.current_staff_id()
         and c.status = 'active')
$$;

comment on function app.can_upload_attachment_path(text) is
  'True when the signed-in user may upload this path: own file record first, active customer.';

create policy attachments_bucket_select on storage.objects for select to authenticated
  using (bucket_id = 'attachments'
         and ((select app.is_super_admin()) or app.can_use_attachment_path(name)));
create policy attachments_bucket_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'attachments' and app.can_upload_attachment_path(name));
-- Files are removed only when their customer is anonymised (the file record is then erased), by
-- someone with "Anonymise customer". Everything else is a soft delete of the file record.
create policy attachments_bucket_delete on storage.objects for delete to authenticated
  using (bucket_id = 'attachments'
         and app.can_use_attachment_path(name)
         and (select app.has_permission('customers.anonymise'))
         and exists (select 1 from public.file_removals r
                     where r.bucket = 'attachments' and r.storage_path = name
                       and r.tenant_id = (select app.current_tenant_id()) and r.status <> 'removed'));
