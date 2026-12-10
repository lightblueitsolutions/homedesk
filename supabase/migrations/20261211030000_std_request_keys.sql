-- Standard v4.1 section 1.3 (step 10): every save carries a one-time key (idempotency key).
-- Tier C (database, every module's saves). Decisions DL-2400 onward. Cards TC-P9M10-01..04.
--
-- The money, points, wallet, voucher, complaint and offline tables already keep a one-time key on
-- each row (request_key, unique per company). Every other save now goes through ONE of three doors
-- that keep the same kind of key in a shared record, public.request_keys, with the same database
-- rule: one row per (company, key). The screen makes the key once per user action and sends it
-- with every try of that action; the same key again returns the first answer and saves nothing.
--
--   public.keyed_action  server-only: wraps every module door (jobs_action, leads_action, admin_action...)
--   public.keyed_write   as the signed-in person: one insert or update on a listed settings or customer table
--   public.keyed_rpc     as the signed-in person: one listed customer or settings function
--
-- keyed_write and keyed_rpc run as the signed-in person (security invoker): row level security,
-- table rights and function rights apply exactly as they did when the server called the table or
-- function directly, so they can never do more than the person could already do.
-- Additive only: no existing table, door or function changes.

-- ---------------------------------------------------------------------------
-- The shared record of used keys
-- ---------------------------------------------------------------------------

create table public.request_keys (
  tenant_id   uuid not null references public.tenants (id),
  request_key uuid not null,
  staff_id    uuid not null,
  scope       text not null check (char_length(scope) between 3 and 200),
  result      jsonb,
  created_at  timestamptz not null default now(),
  primary key (tenant_id, request_key),
  foreign key (tenant_id, staff_id) references public.staff_profiles (tenant_id, id)
);

comment on table public.request_keys is
  'One row per one-time key used by a save (standard 1.3). The same key again returns result and saves nothing. Append-only.';

create index request_keys_staff_idx on public.request_keys (tenant_id, staff_id);

alter table public.request_keys enable row level security;
-- Signed-in users may only read: their own keys, or every key of their company for the Owner
-- (and the platform's super admin, as for every table).
-- Only the reviewed functions below write it. Rows can never be changed or deleted.
revoke all on public.request_keys from public, anon, authenticated;
grant select on public.request_keys to authenticated;
grant select, insert on public.request_keys to service_role;

create policy request_keys_read on public.request_keys for select to authenticated
  using ((select app.is_super_admin())
         or (tenant_id = (select app.current_tenant_id())
             and (staff_id = (select app.current_staff_id()) or (select app.is_owner()))));

create trigger request_keys_no_update before update or delete on public.request_keys
  for each row execute function app.tg_refuse_change();
create trigger request_keys_no_truncate before truncate on public.request_keys
  for each statement execute function app.tg_refuse_change();

-- ---------------------------------------------------------------------------
-- Shared helpers
-- ---------------------------------------------------------------------------

-- The screen's one-time key: a UUID, as for the money tables' request_key (app.money_key).
create or replace function app.request_key_parse(p_value text) returns uuid
language plpgsql immutable
set search_path = ''
as $$
begin
  if p_value is null or p_value !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
    raise exception 'Refresh the page and try again.' using errcode = '22023', hint = 'request_key_invalid';
  end if;
  return p_value::uuid;
end;
$$;

-- Refusal for keyed_write and keyed_rpc (they run as the person, who cannot call app.jobs_fail).
create or replace function app.request_key_refuse() returns void
language plpgsql volatile
set search_path = ''
as $$
begin
  raise exception 'That change cannot be saved.' using errcode = '22023', hint = 'value_invalid';
end;
$$;

-- Has this key been used? Waits for any save with the same key that is still running (so a double
-- tap is worked out one after the other), then returns {"result": <first answer>} or null.
-- A key used by someone else, or for a different save, is refused (request_key_used).
create or replace function app.request_key_find(p_key uuid, p_scope text) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
  v_staff  uuid := app.current_staff_id();
  v_row    public.request_keys;
begin
  if v_tenant is null or v_staff is null then
    perform app.jobs_fail('not_signed_in', 'Not signed in.', '42501');
  end if;
  if p_key is null then
    perform app.jobs_fail('request_key_invalid', 'Refresh the page and try again.', '22023');
  end if;
  perform pg_advisory_xact_lock(hashtextextended('request_key:' || v_tenant::text || ':' || p_key::text, 0));
  select * into v_row from public.request_keys k where k.tenant_id = v_tenant and k.request_key = p_key;
  if not found then
    return null;
  end if;
  if v_row.staff_id is distinct from v_staff or v_row.scope is distinct from p_scope then
    perform app.jobs_fail('request_key_used', 'Refresh the page and try again.', '22023');
  end if;
  return jsonb_build_object('result', v_row.result);
end;
$$;

-- What part of an answer is kept with the key (DL-2413). Only record numbers, states, counts,
-- amounts, dates and yes/no values, by name; any other text (names, mobiles, addresses, notes,
-- reasons, links, codes, tokens) is dropped before it is stored, so the key record never holds
-- personal details or secrets, and "anonymise" and retention clean-up have nothing to reach here.
create or replace function app.request_key_safe_name(p_name text) returns boolean
language sql immutable
set search_path = ''
as $$
  select coalesce(p_name ~ ('^(id|ids|ok|outcome|state|status|kind|type|count|valid|applies|stored|saved'
                             '|locked|matches|event|purpose|role|rule_type|stage_tag|points|balance|amount'
                             '|starts_at|ends_at|version|(is|has|can)_[a-z0-9_]+'
                             '|(job|complaint|order|lead|voucher|receipt|entry|ticket)_number'
                             '|[a-z0-9_]+_(id|ids|count|at|on|tag|kind|type|status|state|amount|points|total))$'),
                  false)
$$;

-- p_mode: 'safe' (a listed name: keep plain values), 'data' (a door's bare answer under "data": keep
-- it only when it is a record number or a short state word, such as "requested"), or 'drop'.
create or replace function app.request_key_keep(p_value jsonb, p_mode text default 'drop') returns jsonb
language plpgsql immutable
set search_path = ''
as $$
begin
  case jsonb_typeof(p_value)
    when 'object' then
      return coalesce((select jsonb_object_agg(e.key, e.kept)
                       from (select x.key,
                                    app.request_key_keep(x.value,
                                      case when app.request_key_safe_name(x.key) then 'safe'
                                           when x.key = 'data' then 'data' else 'drop' end) as kept
                             from jsonb_each(p_value) x) e
                       where e.kept is not null), '{}'::jsonb);
    when 'array' then
      return (select coalesce(jsonb_agg(e.kept order by e.n), '[]'::jsonb)
              from (select x.n, app.request_key_keep(x.v, p_mode) as kept
                    from jsonb_array_elements(p_value) with ordinality as x(v, n)) e
              where e.kept is not null);
    when 'null' then
      return null;
    when 'string' then
      return case when p_mode = 'safe' then p_value
                  when p_mode = 'data'
                       and (p_value #>> '{}') ~ '^([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}|[a-z_]{1,30})$'
                    then p_value end;
    else
      return case when p_mode in ('safe', 'data') then p_value end;
  end case;
end;
$$;

-- Records the first answer of a key, in the same transaction as the save itself: if the save is
-- refused or fails, the key is not recorded and the person can try again with it.
create or replace function app.request_key_save(p_key uuid, p_scope text, p_result jsonb) returns void
language plpgsql volatile security definer
set search_path = ''
as $$
begin
  insert into public.request_keys (tenant_id, request_key, staff_id, scope, result)
  values (app.current_tenant_id(), p_key, app.current_staff_id(), p_scope, app.request_key_keep(p_result));
end;
$$;

-- ---------------------------------------------------------------------------
-- 1. Module doors (server only)
-- ---------------------------------------------------------------------------

-- Saves whose answer carries a secret (a sign-in, booking, location or tracking link, a one-time
-- code, an opened document address, a message text with a link) keep only the fact that the key
-- was used, never the answer: a repeat of one of them is refused as already done (request_key_used)
-- instead of handing the secret out again (DL-2403).
create or replace function app.request_key_secret_answer(p_scope text) returns boolean
language sql immutable
set search_path = ''
as $$
  select p_scope = any (array[
    'access_action:link',
    'booking_action:new_code',
    'booking_action:save_link',
    'memberships_action:share_wallet',
    'locate_action:new_link',
    'sms_options_action:cancel_send_code',
    'sms_options_action:mobile_send_code',
    'field_action:tracking_link',
    'staff_documents_action:open',
    'messaging_action:open_template',
    'messaging_action:open_google_review',
    'messaging_action:send_rating_link',
    'ai_connector_action:set_on'
  ])
$$;

create or replace function public.keyed_action(
  p_door text, p_session_id uuid, p_ip inet, p_action text, p_args jsonb, p_request_key text
) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_key   uuid;
  v_scope text;
  v_prev  jsonb;
  v_out   jsonb;
begin
  -- Every company door. money_action and pay_later_action keep their own per-row keys and are
  -- called directly (unchanged, DL-2401); the platform doors have no company.
  if p_door is null or not (p_door = any (array[
      'access_action', 'admin_action', 'ai_connector_action', 'announcements_action', 'booking_action',
      'branch_hours_action', 'complaint_photos_action', 'complaints_action', 'dashboard_action',
      'delay_alerts_action', 'driver_pay_action', 'earnings_action', 'field_action', 'field_extras_action',
      'incentive_calculator_action', 'jobs_action', 'leads_action', 'locate_action', 'memberships_action',
      'messaging_action', 'offers_action', 'offline_action', 'order_uploads_action', 'points_action',
      'referrals_action', 'retention_action', 'sms_options_action', 'staff_documents_action', 'vouchers_action',
      'setup_wizard_mark'])) then
    perform app.jobs_fail('value_invalid', 'Unknown door.', '22023');
  end if;
  if p_action is null or p_action !~ '^[a-z_]{1,60}$' then
    perform app.jobs_fail('value_invalid', 'Unknown action.', '22023');
  end if;

  perform app.auth_act_as_session(p_session_id);
  v_key := app.request_key_parse(p_request_key);
  v_scope := p_door || ':' || p_action;

  v_prev := app.request_key_find(v_key, v_scope);
  if v_prev is not null then
    if app.request_key_secret_answer(v_scope) then
      perform app.jobs_fail('request_key_used', 'This was already done. Refresh the page.', '22023');
    end if;
    return nullif(v_prev -> 'result', 'null'::jsonb);
  end if;

  if p_door = 'access_action' then
    -- The older door takes the person and the reason as separate values.
    v_out := public.access_action(p_session_id, p_ip, p_action,
                                  nullif(p_args ->> 'staff_id', '')::uuid, p_args ->> 'reason');
  elsif p_door = 'setup_wizard_mark' then
    -- The setup wizard: p_action is "done" or "skip", the step comes in the values.
    v_out := public.setup_wizard_mark(p_session_id, p_ip, p_args ->> 'step', p_action);
  else
    execute format('select public.%I($1, $2, $3, $4)', p_door)
      into v_out using p_session_id, p_ip, p_action, coalesce(p_args, '{}'::jsonb);
  end if;

  perform app.request_key_save(v_key, v_scope,
                               case when app.request_key_secret_answer(v_scope) then null else v_out end);
  return v_out;
end;
$$;

comment on function public.keyed_action(text, uuid, inet, text, jsonb, text) is
  'Server-only: runs a module door once per one-time key; the same key again returns the first answer.';

revoke execute on function public.keyed_action(text, uuid, inet, text, jsonb, text) from public, anon, authenticated;
grant execute on function public.keyed_action(text, uuid, inet, text, jsonb, text) to service_role;

-- ---------------------------------------------------------------------------
-- 2. One insert or update on a listed table, as the signed-in person
-- ---------------------------------------------------------------------------

create or replace function app.request_key_write_tables() returns text[]
language sql immutable
set search_path = ''
as $$
  select array[
    -- Settings (company admin screens)
    'workspaces', 'workspace_stages', 'workspace_custom_fields', 'quick_entry_buttons',
    'quick_entry_button_branches', 'transport_options', 'vehicles', 'vehicle_branches',
    'external_drivers', 'external_driver_branches', 'message_templates', 'workspace_upload_rules',
    'payment_modes',
    -- Customers
    'customers', 'customer_addresses', 'customer_notes', 'customer_flags', 'flag_types', 'attachments'
  ]
$$;

-- p_op: 'insert' (p_row = the new row), 'update' (p_id = the row, p_row = the changes) or
-- 'update_all' (every row of the person's company that row security lets them change and whose
-- values differ, e.g. "set payment for all workspaces"; returns {"count": n}). Returns the saved row (insert, update; null
-- when no row was found or allowed).
create or replace function public.keyed_write(
  p_table text, p_op text, p_id uuid, p_row jsonb, p_request_key text
) returns jsonb
language plpgsql volatile security invoker
set search_path = ''
as $$
declare
  v_key   uuid;
  v_scope text;
  v_prev  jsonb;
  v_cols  text;
  v_bad   text;
  v_out   jsonb;
  v_count integer;
begin
  if p_table is null or not (p_table = any (app.request_key_write_tables()))
     or p_op is null or p_op not in ('insert', 'update', 'update_all')
     or p_row is null or jsonb_typeof(p_row) <> 'object' or p_row = '{}'::jsonb
     or (p_op = 'update' and p_id is null)
     or (p_op = 'update_all' and p_table <> 'workspaces') then
    perform app.request_key_refuse();
  end if;

  -- Only real, changeable columns of the table (never the row's id or its company on update).
  select string_agg(k, ', ') into v_bad
  from jsonb_object_keys(p_row) k
  where not exists (select 1 from pg_attribute a
                    where a.attrelid = ('public.' || p_table)::regclass and a.attname = k
                      and a.attnum > 0 and not a.attisdropped and a.attgenerated = '')
     or k in ('id', 'created_at', 'created_by')
     or (p_op <> 'insert' and k = 'tenant_id');
  if v_bad is not null then
    perform app.request_key_refuse();
  end if;
  select string_agg(quote_ident(k), ', ' order by k) into v_cols from jsonb_object_keys(p_row) k;

  v_key := app.request_key_parse(p_request_key);
  v_scope := 'write:' || p_table || ':' || p_op || coalesce(':' || p_id::text, '');
  v_prev := app.request_key_find(v_key, v_scope);
  if v_prev is not null then
    -- Only the record number was kept: read the row again as the person, under today's rules.
    if v_prev -> 'result' ? 'id' and p_op <> 'update_all' then
      execute format('select to_jsonb(t.*) from public.%I t where t.id = $1', p_table)
        into v_out using (v_prev -> 'result' ->> 'id')::uuid;
      return v_out;
    end if;
    return nullif(v_prev -> 'result', 'null'::jsonb);
  end if;

  if p_op = 'insert' then
    execute format('insert into public.%1$I (%2$s) select %2$s from jsonb_populate_record(null::public.%1$I, $1) '
                   'returning to_jsonb(%1$I.*)', p_table, v_cols)
      into v_out using p_row;
  elsif p_op = 'update' then
    execute format('update public.%1$I set (%2$s) = (select %2$s from jsonb_populate_record(null::public.%1$I, $1)) '
                   'where id = $2 returning to_jsonb(%1$I.*)', p_table, v_cols)
      into v_out using p_row, p_id;
  else
    execute format('update public.%1$I set (%2$s) = (select %2$s from jsonb_populate_record(null::public.%1$I, $1)) '
                   'where tenant_id = (select app.current_tenant_id()) '
                   'and row(%2$s) is distinct from (select row(%2$s) from jsonb_populate_record(null::public.%1$I, $1))',
                   p_table, v_cols)
      using p_row;
    get diagnostics v_count = row_count;
    v_out := jsonb_build_object('count', v_count);
  end if;

  perform app.request_key_save(v_key, v_scope,
                               case when p_op = 'update_all' then v_out
                                    when v_out is null or v_out -> 'id' is null then null
                                    else jsonb_build_object('id', v_out -> 'id') end);
  return v_out;
end;
$$;

comment on function public.keyed_write(text, text, uuid, jsonb, text) is
  'One insert or update on a listed table, as the signed-in person (row security applies), once per one-time key.';

-- ---------------------------------------------------------------------------
-- 3. One listed function, as the signed-in person
-- ---------------------------------------------------------------------------

create or replace function app.request_key_rpc_functions() returns text[]
language sql immutable
set search_path = ''
as $$
  select array[
    -- Customers
    'anonymise_customer', 'change_customer_mobile', 'import_customers',
    'merge_customers', 'create_customer',
    -- Payment modes (settings): removing one with a reason
    'delete_payment_mode',
    -- Settings and personal choices
    'reorder_workspace_stages', 'set_workspace_delivered_column', 'set_my_landing_page',
    'set_my_rail_tone'
  ]
$$;

-- p_args: the function's own argument names (p_...) and values, as the screen sent them before.
-- Returns what the function returns, in the same shape as the database API gave it.
create or replace function public.keyed_rpc(p_fn text, p_args jsonb, p_request_key text) returns jsonb
language plpgsql volatile security invoker
set search_path = ''
as $$
declare
  v_key   uuid;
  v_scope text;
  v_prev  jsonb;
  v_proc  record;
  v_call  text;
  v_bad   text;
  v_out   jsonb;
  v_args  jsonb := coalesce(p_args, '{}'::jsonb);
begin
  if p_fn is null or not (p_fn = any (app.request_key_rpc_functions())) or jsonb_typeof(v_args) <> 'object' then
    perform app.request_key_refuse();
  end if;

  select p.oid, p.proargnames, p.proargtypes, p.proargmodes, p.prorettype, p.proretset,
         t.typtype as ret_kind
  into v_proc
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace join pg_type t on t.oid = p.prorettype
  where n.nspname = 'public' and p.proname = p_fn;
  if not found or (select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                   where n.nspname = 'public' and p.proname = p_fn) <> 1 then
    perform app.request_key_refuse();
  end if;
  -- The person must be allowed to run the function themselves (rights are checked, not bypassed).
  if not has_function_privilege(v_proc.oid, 'execute') then
    raise exception 'permission denied for function %', p_fn using errcode = '42501';
  end if;

  -- Every value sent must be one of the function's input arguments.
  select string_agg(k, ', ') into v_bad
  from jsonb_object_keys(v_args) k
  where not (k = any (coalesce(v_proc.proargnames, '{}'::text[])));
  if v_bad is not null then
    perform app.request_key_refuse();
  end if;

  -- Named arguments, each converted from the JSON value to the argument's own type.
  select string_agg(format('%I => (select x.v from jsonb_to_record(jsonb_build_object(''v'', $1 -> %L)) as x(v %s))',
                           a.name, a.name, format_type(a.typ, null)), ', ' order by a.pos)
  into v_call
  from (
    select u.pos, (v_proc.proargnames)[u.pos] as name, u.typ
    from unnest(v_proc.proargtypes::oid[]) with ordinality as u(typ, pos)
  ) a
  where v_args ? a.name;
  v_call := format('public.%I(%s)', p_fn, coalesce(v_call, ''));

  v_key := app.request_key_parse(p_request_key);
  v_scope := 'rpc:' || p_fn;
  v_prev := app.request_key_find(v_key, v_scope);
  if v_prev is not null then
    return nullif(v_prev -> 'result', 'null'::jsonb);
  end if;

  if v_proc.prorettype = 'void'::regtype then
    execute 'select ' || v_call using v_args;
    v_out := null;
  elsif v_proc.proretset then
    execute format('select coalesce(jsonb_agg(r), ''[]''::jsonb) from %s r', v_call) into v_out using v_args;
  else
    execute format('select to_jsonb(%s)', v_call) into v_out using v_args;
  end if;

  perform app.request_key_save(v_key, v_scope, v_out);
  return v_out;
end;
$$;

comment on function public.keyed_rpc(text, jsonb, text) is
  'One listed function, as the signed-in person (their rights apply), once per one-time key.';

revoke execute on function public.keyed_write(text, text, uuid, jsonb, text) from public, anon;
revoke execute on function public.keyed_rpc(text, jsonb, text) from public, anon;
grant execute on function public.keyed_write(text, text, uuid, jsonb, text) to authenticated, service_role;
grant execute on function public.keyed_rpc(text, jsonb, text) to authenticated, service_role;

revoke execute on function app.request_key_find(uuid, text) from public, anon;
revoke execute on function app.request_key_save(uuid, text, jsonb) from public, anon;
revoke execute on function app.request_key_parse(text) from public, anon;
revoke execute on function app.request_key_refuse() from public, anon;
revoke execute on function app.request_key_secret_answer(text) from public, anon;
revoke execute on function app.request_key_write_tables() from public, anon;
revoke execute on function app.request_key_rpc_functions() from public, anon;
revoke execute on function app.request_key_safe_name(text) from public, anon, authenticated;
revoke execute on function app.request_key_keep(jsonb, text) from public, anon, authenticated;
-- keyed_write and keyed_rpc run as the person and call these two; they only ever touch the
-- person's own keys in their own company.
grant execute on function app.request_key_find(uuid, text) to authenticated, service_role;
grant execute on function app.request_key_save(uuid, text, jsonb) to authenticated, service_role;
grant execute on function app.request_key_parse(text) to authenticated, service_role;
grant execute on function app.request_key_refuse() to authenticated, service_role;
grant execute on function app.request_key_secret_answer(text) to service_role;
grant execute on function app.request_key_write_tables() to authenticated, service_role;
grant execute on function app.request_key_rpc_functions() to authenticated, service_role;
grant execute on function app.request_key_safe_name(text) to service_role;
grant execute on function app.request_key_keep(jsonb, text) to service_role;

-- Phase 4: the Super admin read rule of the new table gets its Support twin (DL-1508).
select app.p4_mirror_support_reads();
