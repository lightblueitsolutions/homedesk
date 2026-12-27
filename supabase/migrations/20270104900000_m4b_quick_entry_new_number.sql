-- M4B (DL-5940). Phase 1 section 7.3 promises an order from the mobile number alone. A number nobody
-- had yet was refused with "Enter the customer's name", which the Quick Entry panel does not ask.
-- The new customer is now called "New <customer word>" and marked as not named yet. The first real
-- name anybody gives takes its place and ends the mark. Until then no message to the customer, and
-- no booking page, uses the stand-in as a name. A first entry still asks for the name.
-- Adds one column with a fixed default; no existing row gets another value.

alter table public.customers add column is_name_pending boolean not null default false;
comment on column public.customers.is_name_pending is
  'True while the name is only a stand-in ("New Customer") from a Quick Entry without a name (DL-5940). Ends by itself when the name changes.';

-- However the name is changed, the mark ends with it.
create function app.tg_customer_named() returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.name is distinct from old.name then
    new.is_name_pending := false;
  end if;
  return new;
end;
$$;
create trigger customers_named before update of name on public.customers
  for each row execute function app.tg_customer_named();

create function app.customer_word(p_tenant_id uuid) returns text
language sql stable
set search_path = ''
as $$
  select coalesce((select nullif(btrim(s.customer_label_singular), '') from public.tenant_settings s
                   where s.tenant_id = p_tenant_id), 'Customer')
$$;

-- What a message calls the customer: the name, or only the company's word while there is no name.
create function app.customer_called(p_customer public.customers) returns text
language sql stable
set search_path = ''
as $$
  select case when p_customer.is_name_pending then app.customer_word(p_customer.tenant_id)
              else p_customer.name end
$$;

-- Gives a customer without a name the name somebody typed. A customer with a name keeps it.
create function app.customer_give_name(p_tenant_id uuid, p_customer_id uuid, p_name text) returns void
language sql
set search_path = ''
as $$
  update public.customers c set name = btrim(p_name)
  where c.tenant_id = p_tenant_id and c.id = p_customer_id and c.is_name_pending
    and nullif(btrim(p_name), '') is not null
$$;

revoke all on function app.tg_customer_named(), app.customer_word(uuid), app.customer_called(public.customers),
  app.customer_give_name(uuid, uuid, text) from public, anon, authenticated;

create function pg_temp.change_function(p_function regprocedure, p_find text, p_put text, p_times integer default 1) returns void
language plpgsql as $$
declare
  v_def text := pg_get_functiondef(p_function);
begin
  if array_length(string_to_array(v_def, p_find), 1) is distinct from p_times + 1 then
    raise exception 'The place to change was not found % time(s) in %', p_times, p_function;
  end if;
  execute replace(v_def, p_find, p_put);
end;
$$;

-- An entry: a Quick Entry may leave the name out.
select pg_temp.change_function('app.jobs_customer_for_entry(uuid, text, boolean, text, text)',
$find$  if nullif(btrim(p_name), '') is null then$find$,
$put$  if nullif(btrim(p_name), '') is null and p_source is distinct from 'quick_entry' then$put$);
select pg_temp.change_function('app.jobs_customer_for_entry(uuid, text, boolean, text, text)',
$find$    insert into public.customers (tenant_id, mobile, name, source, created_by)
    values (p_tenant_id, v_mobile, btrim(p_name),$find$,
$put$    insert into public.customers (tenant_id, mobile, name, is_name_pending, source, created_by)
    values (p_tenant_id, v_mobile, coalesce(nullif(btrim(p_name), ''), 'New ' || app.customer_word(p_tenant_id)),
            nullif(btrim(p_name), '') is null,$put$);
select pg_temp.change_function('app.jobs_customer_for_entry(uuid, text, boolean, text, text)',
$find$return v_id;$find$,
$put$perform app.customer_give_name(p_tenant_id, v_id, p_name);
  return v_id;$put$, 2);

-- A number added later that belongs to a customer without a name: the name on the order goes along.
select pg_temp.change_function('public.set_job_mobile(uuid, text)',
$find$    perform app.jobs_move_customer(v_job, v_target);$find$,
$put$    perform app.customer_give_name(v_job.tenant_id, v_target,
      (select c.name from public.customers c
       where c.tenant_id = v_job.tenant_id and c.id = v_job.customer_id and not c.is_name_pending));
    perform app.jobs_move_customer(v_job, v_target);$put$);

-- Two records joined: a real name is not lost to a stand-in.
select pg_temp.change_function('public.merge_customers(uuid, uuid, text)',
$find$  update public.customers k
  set last_job_at = $find$,
$put$  perform app.customer_give_name(v_tenant, p_keep_id,
    (select m.name from public.customers m
     where m.tenant_id = v_tenant and m.id = p_merge_id and not m.is_name_pending));
  update public.customers k
  set last_job_at = $put$);

-- The booking page asks a customer without a name for it.
select pg_temp.change_function('public.booking_session_info(text, inet)',
$find$    'name', v_customer.name,$find$,
$put$    'name', case when v_customer.is_name_pending then null else v_customer.name end,$put$);
select pg_temp.change_function('public.booking_submit(text, inet, jsonb)',
$find$      return jsonb_build_object('state', 'call_branch');
    end if;
  else
    if v_name is null$find$,
$put$      return jsonb_build_object('state', 'call_branch');
    end if;
    if (select c.is_name_pending from public.customers c where c.tenant_id = v_s.tenant_id and c.id = v_customer) then
      if v_name is null or char_length(v_name) > 100 then
        return jsonb_build_object('state', 'name_required');
      end if;
      perform app.customer_give_name(v_s.tenant_id, v_customer, v_name);
    end if;
  else
    if v_name is null$put$);

-- Messages to the customer.
select pg_temp.change_function('app.msg_values(public.jobs)',
  $find$coalesce(v_customer.name, '')$find$, $put$coalesce(app.customer_called(v_customer), '')$put$);
select pg_temp.change_function('app.field_issue_tracking_link(uuid)',
  $find$coalesce(v_customer.name, '')$find$, $put$coalesce(app.customer_called(v_customer), '')$put$);
select pg_temp.change_function('app.recurring_message(jsonb)',
  $find$'customer name', coalesce(v_cust.name, '')$find$, $put$'customer name', coalesce(app.customer_called(v_cust), '')$put$);
select pg_temp.change_function('app.pay_later_open_reminder(jsonb)',
  $find$'customer_name', coalesce(v_cust.name, '')$find$, $put$'customer_name', coalesce(app.customer_called(v_cust), '')$put$);
select pg_temp.change_function('app.msg_open_google_review(uuid)',
  $find$(select c.name from public.customers c$find$, $put$(select app.customer_called(c) from public.customers c$put$);
select pg_temp.change_function('app.msg_send_rating_link(uuid)',
  $find$(select c.name from public.customers c$find$, $put$(select app.customer_called(c) from public.customers c$put$);

drop function pg_temp.change_function(regprocedure, text, text, integer);
