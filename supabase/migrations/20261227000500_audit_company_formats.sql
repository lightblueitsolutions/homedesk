-- Company formats in the texts the database writes itself (audit FEAT-01, DL-5380, TC-P17M1-07).
-- Screens print dates, times, numbers and amounts the way the company chose. Messages, alerts and
-- slot times did not: they always used "24 Nov 2026", a 24-hour clock and Indian grouping. They now
-- use the company's settings, with a branch's own format first where it has one. Only texts written
-- from now on change; no stored row is touched.

-- The settings in force for a branch, or the company's when there is no branch, in the shape
-- resolveRegional() reads. Keep the rules equal to src/core/regional/formats.ts.
create function app.regional_for(p_tenant_id uuid, p_branch_id uuid default null)
returns jsonb
language sql stable security definer set search_path to ''
as $$
  select jsonb_build_object(
    'country_code', coalesce(b.override_country_code, ts.country_code),
    'state_code', case when b.override_country_code is not null then b.override_state_code
                       else coalesce(b.override_state_code, ts.state_code) end,
    'phone_country_code', coalesce(b.override_phone_country_code, ts.phone_country_code),
    'time_zone', coalesce(b.override_time_zone, ts.time_zone),
    'currency_code', ts.currency_code,
    'time_format', coalesce(b.override_time_format, ts.time_format),
    'date_format', coalesce(b.override_date_format, ts.date_format),
    'number_format', coalesce(b.override_number_format, ts.number_format))
  from public.tenant_settings ts
  left join public.branches b on b.tenant_id = ts.tenant_id and b.id = p_branch_id and b.uses_own_format
  where ts.tenant_id = p_tenant_id
$$;

create function app.fmt_date(p_day date, p_rs jsonb)
returns text
language sql stable set search_path to ''
as $$
  select to_char(p_day, case p_rs ->> 'date_format'
    when 'DD/MM/YYYY' then 'DD/MM/YYYY'
    when 'MM/DD/YYYY' then 'MM/DD/YYYY'
    when 'DD-MM-YYYY' then 'DD-MM-YYYY'
    when 'DD.MM.YYYY' then 'DD.MM.YYYY'
    when 'D MMM YYYY' then 'FMDD Mon YYYY'
    else 'YYYY-MM-DD' end)
$$;

create function app.fmt_time(p_time time, p_rs jsonb)
returns text
language sql stable set search_path to ''
as $$
  select to_char(p_time, case p_rs ->> 'time_format' when '12h' then 'FMHH12:MI AM' else 'HH24:MI' end)
$$;

create function app.fmt_number(p_value numeric, p_rs jsonb, p_decimals integer default 2)
returns text
language plpgsql immutable set search_path to ''
as $$
declare
  v_value numeric := round(coalesce(p_value, 0), p_decimals);
  v_whole text := split_part(abs(v_value)::text, '.', 1);
  v_part  text := split_part(abs(v_value)::text, '.', 2);
  v_style text := coalesce(p_rs ->> 'number_format', 'comma_dot');
  v_group text := case v_style when 'dot_comma' then '.' when 'space_comma' then ' '
                               when 'apostrophe_dot' then '''' else ',' end;
begin
  if v_style = 'indian' and length(v_whole) > 3 then
    v_whole := regexp_replace(left(v_whole, -3), '(\d)(?=(\d\d)+$)', '\1,', 'g') || ',' || right(v_whole, 3);
  else
    v_whole := regexp_replace(v_whole, '(\d)(?=(\d\d\d)+$)', '\1' || v_group, 'g');
  end if;
  return case when v_value < 0 then '-' else '' end || v_whole
    || case when v_part = '' then ''
            else (case when v_style in ('dot_comma', 'space_comma') then ',' else '.' end) || v_part end;
end;
$$;

create function app.fmt_money(p_amount numeric, p_rs jsonb)
returns text
language sql immutable set search_path to ''
as $$
  select case when round(coalesce(p_amount, 0), 2) < 0 then '-' else '' end
    || case coalesce(p_rs ->> 'currency_code', 'INR')
         when 'INR' then '₹' when 'USD' then '$' when 'EUR' then '€' when 'GBP' then '£' when 'JPY' then '¥'
         else (p_rs ->> 'currency_code') || ' ' end
    || app.fmt_number(abs(coalesce(p_amount, 0)), p_rs)
$$;

revoke all on function app.regional_for(uuid, uuid), app.fmt_date(date, jsonb), app.fmt_time(time, jsonb),
  app.fmt_number(numeric, jsonb, integer), app.fmt_money(numeric, jsonb) from public, anon, authenticated;

-- The formats for a page nobody signs in to: a rating or tracking link (the branch's), a booking
-- link, a shared wallet page or a sign-in link (the company's: appointment times are in the
-- company's style, because one calendar shows every branch). The app's server asks with the link's
-- own code. The answer says how to write a date and an amount.
create function public.link_regional(p_kind text, p_token text)
returns jsonb
language plpgsql stable security definer set search_path to ''
as $$
declare
  v_tenant uuid;
  v_branch uuid;
begin
  if p_token is null or p_token !~ '^[A-Za-z0-9_-]{16,64}$' then
    return null;
  end if;
  if p_kind = 'rating' then
    select l.tenant_id, l.branch_id into v_tenant, v_branch
    from public.rating_links l where l.token_hash = extensions.digest(p_token, 'sha256');
  elsif p_kind = 'tracking' then
    select l.tenant_id, l.branch_id into v_tenant, v_branch
    from public.tracking_links l where l.token_hash = extensions.digest(p_token, 'sha256');
  elsif p_kind = 'booking' then
    select l.tenant_id into v_tenant
    from public.booking_links l where l.link_code_hash = extensions.digest(p_token, 'sha256');
  elsif p_kind = 'wallet' then
    select l.tenant_id into v_tenant
    from public.wallet_share_links l where l.token_hash = app.auth_hash_token(p_token);
  elsif p_kind = 'sign_in' then
    select sp.tenant_id into v_tenant
    from app_auth.one_time_links l
    join public.staff_profiles sp on sp.id = l.staff_id
    where l.token_hash = app.auth_hash_token(p_token);
  end if;
  return case when v_tenant is not null then app.regional_for(v_tenant, v_branch) end;
end;
$$;

revoke all on function public.link_regional(text, text) from public, anon, authenticated;
grant execute on function public.link_regional(text, text) to service_role;

CREATE OR REPLACE FUNCTION app.message_amount_due(p_job jobs)
 RETURNS text
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_totals   record;
  v_amount   numeric;
begin
  select * into v_totals from app.money_bill_totals(p_job.tenant_id, app.money_bill_id(p_job));
  if coalesce(v_totals.grand_total_amount, 0) = 0 then
    return null;
  end if;
  v_amount := greatest(coalesce(v_totals.balance_due_amount, 0), 0);
  return app.fmt_money(v_amount, app.regional_for(p_job.tenant_id, p_job.branch_id));
end;
$function$;

CREATE OR REPLACE FUNCTION app.msg_values(p_job jobs)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_customer public.customers;
  v_branch   public.branches;
  v_settings public.tenant_settings;
  v_staff    text;
  v_driver   text;
  v_dphone   text;
  v_vehicle  text;
begin
  select * into v_customer from public.customers c where c.tenant_id = p_job.tenant_id and c.id = p_job.customer_id;
  select * into v_branch from public.branches b where b.tenant_id = p_job.tenant_id and b.id = p_job.branch_id;
  select * into v_settings from public.tenant_settings ts where ts.tenant_id = p_job.tenant_id;
  -- The person doing the job: the assigned staff member, else the person sending.
  select sp.full_name into v_staff from public.job_assignments a
  join public.staff_profiles sp on sp.tenant_id = a.tenant_id and sp.id = a.staff_id
  where a.tenant_id = p_job.tenant_id and a.job_id = p_job.id and a.assignment_role = 'assigned' and a.removed_at is null
  order by a.created_at limit 1;
  if v_staff is null then
    select sp.full_name into v_staff from public.staff_profiles sp
    where sp.tenant_id = p_job.tenant_id and sp.id = app.current_staff_id();
  end if;
  if p_job.driver_staff_id is not null then
    select sp.full_name, sp.mobile into v_driver, v_dphone from public.staff_profiles sp
    where sp.tenant_id = p_job.tenant_id and sp.id = p_job.driver_staff_id;
  elsif p_job.external_driver_id is not null then
    select d.name, d.phone, d.vehicle_number into v_driver, v_dphone, v_vehicle from public.external_drivers d
    where d.tenant_id = p_job.tenant_id and d.id = p_job.external_driver_id;
  end if;
  if p_job.vehicle_id is not null then
    select v.vehicle_number into v_vehicle from public.vehicles v where v.tenant_id = p_job.tenant_id and v.id = p_job.vehicle_id;
  end if;

  return jsonb_build_object(
    'customer name', coalesce(v_customer.name, ''),
    'customer label', coalesce(v_settings.customer_label_singular, ''),
    'job number', p_job.job_number,
    'workspace', (select w.display_name from public.workspaces w where w.tenant_id = p_job.tenant_id and w.id = p_job.workspace_id),
    'branch trade name', v_branch.trade_name,
    'branch phone', v_branch.phone,
    'google review link', coalesce(v_branch.google_review_link, ''),
    'amount due', coalesce(app.message_amount_due(p_job), ''),
    'staff name', coalesce(v_staff, ''),
    'driver name', coalesce(v_driver, ''),
    'driver phone', coalesce(v_dphone, ''),
    'vehicle number', coalesce(v_vehicle, ''),
    -- DL-131: the date and time the customer asked for (requested date, typed time window).
    'date', app.fmt_date(p_job.requested_on, app.regional_for(p_job.tenant_id, p_job.branch_id)),
    'time', coalesce(p_job.requested_window, ''));
end;
$function$;

CREATE OR REPLACE FUNCTION app.field_issue_tracking_link(p_job_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_job      public.jobs;
  v_settings public.tenant_settings;
  v_token    text;
  v_customer public.customers;
  v_branch   public.branches;
  v_template text;
  v_staff    public.staff_profiles;
  v_vehicle  text;
  v_cc       text;
  v_rs       jsonb;
  v_now      timestamp;
begin
  v_job := app.jobs_load(p_job_id);
  select * into v_settings from public.tenant_settings ts where ts.tenant_id = v_job.tenant_id;
  if not (app.field_can_dispatch(v_job) or (app.field_on_team(v_job) and v_settings.is_contact_sharing_on)) then
    perform app.jobs_fail('not_allowed', 'You cannot send the tracking link for this job.', '42501');
  end if;
  if v_job.external_driver_id is not null then
    perform app.jobs_fail('external_driver', 'Orders with an external driver have no tracking link.');
  end if;
  if not app.field_link_allowed(v_job) then
    perform app.jobs_fail('link_not_ready', 'The link is ready once this order is dispatched on its own or started.');
  end if;

  update public.tracking_links set revoked_at = now(), revoked_by = app.current_staff_id()
  where tenant_id = v_job.tenant_id and job_id = v_job.id and revoked_at is null;
  -- 32 random bytes: a 43-character code (standard v4.1 section 1.6, DL-2500).
  v_token := rtrim(translate(encode(extensions.gen_random_bytes(32), 'base64'), '+/', '-_'), '=');
  insert into public.tracking_links (tenant_id, job_id, branch_id, token_hash, expires_at)
  values (v_job.tenant_id, v_job.id, v_job.branch_id, extensions.digest(v_token, 'sha256'), now() + interval '12 hours');

  select * into v_customer from public.customers c where c.tenant_id = v_job.tenant_id and c.id = v_job.customer_id;
  select * into v_branch from public.branches b where b.tenant_id = v_job.tenant_id and b.id = v_job.branch_id;
  select * into v_staff from public.staff_profiles sp where sp.tenant_id = v_job.tenant_id and sp.id = app.field_tracked_staff(v_job);
  select v.vehicle_number into v_vehicle from public.vehicles v where v.tenant_id = v_job.tenant_id and v.id = v_job.vehicle_id;
  select t.message_text into v_template from public.message_templates t
  where t.tenant_id = v_job.tenant_id and t.workspace_id = v_job.workspace_id and t.when_used = 'dispatched_tracking' and t.is_active;
  v_cc := regexp_replace(app.tenant_phone_country_code(v_job.tenant_id), '[^0-9]', '', 'g');
  v_rs := app.regional_for(v_job.tenant_id, v_job.branch_id);
  v_now := now() at time zone (v_rs ->> 'time_zone');

  return jsonb_build_object(
    'token', v_token,
    'whatsapp_number', case when v_customer.mobile is not null then ltrim(v_customer.mobile, '+') end,
    'message', case when v_template is null then null else
      replace(replace(replace(replace(replace(replace(replace(replace(replace(replace(replace(replace(v_template,
        '{customer name}', coalesce(v_customer.name, '')),
        '{customer label}', v_settings.customer_label_singular),
        '{job number}', v_job.job_number),
        '{staff name}', coalesce(v_staff.full_name, '')),
        '{driver name}', coalesce(v_staff.full_name, '')),
        -- The driver's own number only when the company shares contacts; otherwise the branch's.
        '{driver phone}', coalesce(case when v_settings.is_contact_sharing_on then v_staff.mobile end, v_branch.phone, '')),
        '{vehicle number}', coalesce(v_vehicle, '')),
        '{branch trade name}', v_branch.trade_name),
        '{branch phone}', coalesce(v_branch.phone, '')),
        '{workspace}', (select w.display_name from public.workspaces w where w.tenant_id = v_job.tenant_id and w.id = v_job.workspace_id)),
        '{date}', app.fmt_date(v_now::date, v_rs)),
        '{time}', app.fmt_time(v_now::time, v_rs))
    end);
end;
$function$;

CREATE OR REPLACE FUNCTION app.pay_later_open_reminder(p_args jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_caller   record;
  v_customer uuid;
  v_cust     public.customers;
  v_wallet   public.wallets;
  v_job      public.jobs;
  v_tpl      public.message_templates;
  v_values   jsonb;
  v_amount   text;
  v_fill     jsonb;
begin
  select * into v_caller from app.jobs_caller();
  if not coalesce(app.can_read_wallets(), false) then
    perform app.jobs_fail('not_allowed', 'You cannot see Pay Later balances.', '42501');
  end if;
  v_customer := app.pay_later_customer_arg(v_caller.tenant_id, p_args ->> 'customer_id');
  select * into v_cust from public.customers c where c.tenant_id = v_caller.tenant_id and c.id = v_customer;
  if v_cust.mobile is null then
    perform app.jobs_fail('no_mobile', 'This customer has no mobile number.');
  end if;
  select * into v_wallet from public.wallets w
  where w.tenant_id = v_caller.tenant_id and w.customer_id = v_customer
  for update;
  if v_wallet.id is null or v_wallet.pay_later_balance_amount <= 0 then
    perform app.jobs_fail('nothing_owed', 'This customer owes nothing on Pay Later.');
  end if;
  v_job := app.pay_later_anchor_job(v_caller.tenant_id, v_customer);
  v_amount := app.fmt_money(v_wallet.pay_later_balance_amount, app.regional_for(v_caller.tenant_id, v_job.branch_id));
  if v_job.id is not null then
    select * into v_tpl from public.message_templates t
    where t.tenant_id = v_caller.tenant_id and t.workspace_id = v_job.workspace_id
      and t.when_used = 'pay_later_reminder' and t.is_active;
    v_values := app.msg_values(v_job) || jsonb_build_object('amount due', v_amount);
  end if;
  v_fill := case when v_tpl.id is null then jsonb_build_object('text', null, 'empty', '[]'::jsonb)
                 else app.msg_fill(v_tpl.message_text, v_values) end;
  update public.wallets set last_reminder_at = now(), last_reminder_by = v_caller.staff_id where id = v_wallet.id;
  return v_fill || jsonb_build_object(
    'number', ltrim(v_cust.mobile, '+'),
    'customer_name', coalesce(v_cust.name, ''),
    'amount', v_amount,
    'trade_name', coalesce((select b.trade_name from public.branches b
                            where b.tenant_id = v_caller.tenant_id and b.id = v_job.branch_id), ''),
    'template_name', v_tpl.name);
end;
$function$;

CREATE OR REPLACE FUNCTION app.run_staff_document_expiry()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_doc   record;
  v_owner uuid;
  v_n     integer := 0;
begin
  for v_doc in
    select d.id, d.tenant_id, d.staff_id, d.expires_on, c.label, s.full_name
    from public.staff_documents d
    join public.choice_lists c on c.tenant_id = d.tenant_id and c.id = d.document_type_id
    join public.staff_profiles s on s.tenant_id = d.tenant_id and s.id = d.staff_id
    -- No notices about people who have left (review S2, DL-1481).
    where d.removed_at is null and s.status <> 'disabled' and d.expiry_alert_at is null and d.expires_on is not null
      and d.expires_on <= app.tenant_today(d.tenant_id) + 30
      and app.staff_doc_is_stored(d.storage_path, d.size_bytes)
    for update of d skip locked
  loop
    for v_owner in
      select o.id from public.staff_profiles o
      where o.tenant_id = v_doc.tenant_id and o.status = 'active' and app.auth_is_owner_role(o.role_id)
    loop
      perform app.notify(v_doc.tenant_id, v_owner, 'access.staff_document_expiring',
                         jsonb_build_object('type', v_doc.label, 'name', v_doc.full_name,
                                            'date', app.fmt_date(v_doc.expires_on, app.regional_for(v_doc.tenant_id))),
                         'staff_documents', v_doc.id, '/staff-documents?staff=' || v_doc.staff_id::text);
    end loop;
    update public.staff_documents d set expiry_alert_at = now() where d.id = v_doc.id;
    v_n := v_n + 1;
  end loop;
  return v_n;
end;
$function$;

CREATE OR REPLACE FUNCTION app.run_free_delivery_alerts(p_now timestamp with time zone DEFAULT now())
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  e       record;
  v_staff uuid;
  v_n     integer := 0;
begin
  for e in
    select f.*, c.name as customer_name, c.preferred_branch_id
    from public.free_delivery_entitlements f
    join public.customers c on c.tenant_id = f.tenant_id and c.id = f.customer_id
    where f.removed_at is null and f.ending_alert_at is null and f.ends_at is not null
      and f.ends_at > p_now and f.ends_at <= p_now + interval '7 days'
      and app.module_on(f.tenant_id, 'loyalty')
    for update of f skip locked
  loop
    for v_staff in
      select distinct x from (
        select e.created_by as x where e.created_by is not null
        union all
        select s from app.branch_staff_with(e.tenant_id, e.preferred_branch_id, 'customers.manage_free_delivery') s
        where e.preferred_branch_id is not null
        union all
        select sp.id from public.staff_profiles sp join public.roles r on r.id = sp.role_id
        where e.preferred_branch_id is null and sp.tenant_id = e.tenant_id and r.base_key = 'owner' and sp.status = 'active'
      ) t
      where x is not null
    loop
      perform app.notify(e.tenant_id, v_staff, 'customers.free_delivery_ending',
                         jsonb_build_object('customer', coalesce(e.customer_name, ''),
                                            'ends_on', app.fmt_date((e.ends_at at time zone coalesce(app.regional_for(e.tenant_id) ->> 'time_zone', 'UTC'))::date,
                                                                    app.regional_for(e.tenant_id))),
                         'customers', e.customer_id, '/customers/' || e.customer_id);
    end loop;
    update public.free_delivery_entitlements set ending_alert_at = p_now where tenant_id = e.tenant_id and id = e.id;
    v_n := v_n + 1;
  end loop;
  return v_n;
end;
$function$;

CREATE OR REPLACE FUNCTION app.booking_slot_label(p_tenant_id uuid, p_starts timestamp with time zone, p_ends timestamp with time zone)
 RETURNS text
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$#variable_conflict use_column
begin
  return (select q.v from (
select app.fmt_time((p_starts at time zone (r.rs ->> 'time_zone'))::time, r.rs) || ' to '
         || app.fmt_time((p_ends at time zone (r.rs ->> 'time_zone'))::time, r.rs)
  from (select app.regional_for(p_tenant_id)) as r(rs)
  ) as q(v) limit 1);
end;$function$;
