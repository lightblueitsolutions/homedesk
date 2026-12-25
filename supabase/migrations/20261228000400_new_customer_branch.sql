-- M2, card TC-P21M2-05 (DL-5417). Phase 1 section 6.2: a new customer's preferred branch is the branch
-- where they were created. The Add customer screen did that; a new order, a booking and the file
-- import left it empty, so those customers vanished when the list was filtered by branch.
-- Only customers created from now on get it. No existing row is changed.

-- 1. Created together with an order (New entry, Quick Entry, booking link): that order's branch.
create function app.tg_jobs_new_customer_branch() returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  -- now() is the start of this save, so it equals created_at only for a customer made by this save.
  update public.customers c set preferred_branch_id = new.branch_id
  where c.tenant_id = new.tenant_id and c.id = new.customer_id
    and c.preferred_branch_id is null and c.created_at = now();
  return null;
end;
$$;
revoke all on function app.tg_jobs_new_customer_branch() from public, anon, authenticated;

create trigger jobs_new_customer_branch after insert on public.jobs
  for each row execute function app.tg_jobs_new_customer_branch();

-- 2. Created by a file import: the branch chosen on the import screen. The rest of the function is
-- the version of 20261211200000. An app that does not send the branch yet still works.
drop function public.import_customers(jsonb, boolean);
create function public.import_customers(p_rows jsonb, p_dry_run boolean default true, p_branch_id uuid default null)
returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  v_tenant   uuid := app.current_tenant_id();
  v_cc       text;
  v_row      jsonb;
  v_index    integer;
  v_line     integer;
  v_mobile   text;
  v_name     text;
  v_address  text;
  v_pin      text;
  v_country  text;
  v_pattern  text;
  v_postal   text;
  v_flags    text[];
  v_flag     text;
  v_flag_ids uuid[];
  v_flag_id  uuid;
  v_seen     text[] := '{}';
  v_existing public.customers;
  v_id       uuid;
  v_new      integer := 0;
  v_updated  integer := 0;
  v_errors   jsonb := '[]';
begin
  if v_tenant is null then
    raise exception 'Sign in first.' using errcode = '42501';
  end if;
  if not app.has_permission('customers.import') then
    raise exception 'You do not have permission to import customers.' using errcode = '42501';
  end if;
  if jsonb_typeof(p_rows) is distinct from 'array' then
    raise exception 'Rows must be a list.' using errcode = '22023';
  end if;
  if jsonb_array_length(p_rows) > 5000 then
    raise exception 'A file can have at most 5,000 rows.' using errcode = '22023';
  end if;
  -- The branch the new customers belong to: one this person can see (DL-5417).
  if p_branch_id is not null and not exists (select 1 from public.branches b
       where b.tenant_id = v_tenant and b.id = p_branch_id and app.can_see_branch(b.id)) then
    raise exception 'Choose one of your branches.' using errcode = '22023', hint = 'branch_invalid';
  end if;
  v_cc := app.tenant_phone_country_code(v_tenant);
  -- The company's country decides the postal code's form (standard 12.5, review B2, DL-2716).
  select ts.country_code, c.postal_pattern, coalesce(c.postal_label, 'postal_code')
  into v_country, v_pattern, v_postal
  from public.tenant_settings ts left join public.region_countries c on c.code = ts.country_code
  where ts.tenant_id = v_tenant;
  v_postal := case v_postal when 'pin_code' then 'PIN code' when 'zip_code' then 'ZIP code'
                            when 'postcode' then 'postcode' when 'eircode' then 'Eircode' else 'postal code' end;

  begin
    for v_row, v_index in select r, i from jsonb_array_elements(p_rows) with ordinality as t(r, i) loop
      v_line := coalesce((v_row ->> 'line')::integer, v_index::integer + 1);
      begin
        v_mobile := app.normalise_phone(v_row ->> 'mobile', v_cc);
        v_name := nullif(btrim(v_row ->> 'name'), '');
        v_address := nullif(btrim(v_row ->> 'address'), '');
        v_pin := app.address_postal_normal(v_row ->> 'pin_code', v_country);
        if v_mobile is null or not app.phone_is_valid(v_mobile, v_cc) then
          raise exception 'Mobile is missing or not valid. %', app.phone_rule_text(v_cc) using errcode = 'HD001';
        end if;
        if v_mobile = any (v_seen) then
          raise exception 'This mobile appears earlier in the file.' using errcode = 'HD001';
        end if;
        if v_name is null then
          raise exception 'Name is missing.' using errcode = 'HD001';
        end if;
        if v_pattern is null and v_pin is not null then
          raise exception 'The company''s country does not use postal codes: leave pin_code empty.' using errcode = 'HD001';
        end if;
        if v_address is not null and v_pattern is not null and (v_pin is null or v_pin !~ v_pattern) then
          raise exception 'An address needs a valid %.', v_postal using errcode = 'HD001';
        end if;
        if v_address is null and v_pin is not null then
          raise exception 'A % needs an address.', v_postal using errcode = 'HD001';
        end if;
        v_flag_ids := '{}';
        v_flags := array_remove(array(select nullif(btrim(x), '')
                                      from unnest(string_to_array(coalesce(v_row ->> 'flags', ''), ';')) x), null);
        foreach v_flag in array v_flags loop
          select ft.id into v_flag_id from public.flag_types ft
          where ft.tenant_id = v_tenant and ft.is_active and lower(ft.name) = lower(v_flag);
          if v_flag_id is null then
            raise exception 'Unknown flag "%". Add it in flag settings first.', v_flag using errcode = 'HD001';
          end if;
          v_flag_ids := v_flag_ids || v_flag_id;
        end loop;
        v_seen := v_seen || v_mobile;

        select * into v_existing from public.customers c where c.tenant_id = v_tenant and c.mobile = v_mobile;
        if v_existing.id is not null then
          v_id := app.resolve_merged_customer(v_tenant, v_existing.id);
          -- Fill only what is empty. Never overwrite.
          update public.customers c
          set alternate_phone = coalesce(c.alternate_phone, nullif(btrim(v_row ->> 'alternate_phone'), ''))
          where c.tenant_id = v_tenant and c.id = v_id and c.alternate_phone is null
            and nullif(btrim(v_row ->> 'alternate_phone'), '') is not null;
          if v_address is not null and not exists (
               select 1 from public.customer_addresses a
               where a.tenant_id = v_tenant and a.customer_id = v_id and a.deleted_at is null and a.erased_at is null) then
            insert into public.customer_addresses (tenant_id, customer_id, address_text, pin_code, map_link)
            values (v_tenant, v_id, v_address, v_pin, nullif(btrim(v_row ->> 'map_link'), ''));
          end if;
          if nullif(btrim(v_row ->> 'notes'), '') is not null and not exists (
               select 1 from public.customer_notes n
               where n.tenant_id = v_tenant and n.customer_id = v_id and n.deleted_at is null and n.erased_at is null) then
            insert into public.customer_notes (tenant_id, customer_id, body) values (v_tenant, v_id, btrim(v_row ->> 'notes'));
          end if;
          v_updated := v_updated + 1;
        else
          insert into public.customers (tenant_id, mobile, name, alternate_phone, source, preferred_branch_id)
          values (v_tenant, v_mobile, v_name, nullif(btrim(v_row ->> 'alternate_phone'), ''), 'import', p_branch_id)
          returning id into v_id;
          if v_address is not null then
            insert into public.customer_addresses (tenant_id, customer_id, address_text, pin_code, map_link)
            values (v_tenant, v_id, v_address, v_pin, nullif(btrim(v_row ->> 'map_link'), ''));
          end if;
          if nullif(btrim(v_row ->> 'notes'), '') is not null then
            insert into public.customer_notes (tenant_id, customer_id, body) values (v_tenant, v_id, btrim(v_row ->> 'notes'));
          end if;
          v_new := v_new + 1;
        end if;
        foreach v_flag_id in array v_flag_ids loop
          insert into public.customer_flags (tenant_id, customer_id, flag_type_id)
          select v_tenant, v_id, v_flag_id
          where not exists (select 1 from public.customer_flags f
                            where f.tenant_id = v_tenant and f.customer_id = v_id
                              and f.flag_type_id = v_flag_id and f.removed_at is null);
        end loop;
      exception when others then
        v_errors := v_errors || jsonb_build_array(jsonb_build_object(
          'line', v_line,
          'message', case when sqlstate = 'HD001' then sqlerrm else 'Could not save this row: ' || sqlerrm end));
      end;
    end loop;
    if p_dry_run then
      -- Undo everything this preview did; the counts above are kept.
      raise exception 'preview' using errcode = 'HD000';
    end if;
  exception when sqlstate 'HD000' then
    null;
  end;

  if not p_dry_run then
    perform app.log_customer_import(v_new, v_updated, jsonb_array_length(v_errors));
  end if;
  return jsonb_build_object('new', v_new, 'updated', v_updated, 'errors', v_errors, 'dry_run', p_dry_run);
end;
$$;

revoke all on function public.import_customers(jsonb, boolean, uuid) from public, anon;
grant execute on function public.import_customers(jsonb, boolean, uuid) to authenticated, service_role;
comment on function public.import_customers(jsonb, boolean, uuid) is
  'CSV import: adds new customers with the chosen branch, fills empty fields of existing ones, reports bad rows. Preview with p_dry_run.';
