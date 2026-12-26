-- Product Admin Console, part 5: what the console reads and does (standard 8.1 §24.6, §24.8, §1.7).
-- Cards TC-P24M12-05, -09, -10.
--  * public.console_read: every page. Needs an open console session; gives no person, customer or order.
--  * public.console_action: every change. Needs an open session AND a second step from the last 5
--    minutes, checked here, then runs the product's existing checked functions as that Product Admin
--    and writes the console log. Both are for the server only.
-- Changes no existing row.

-- An SMS top-up can say what was paid and under which reference (never a card or bank number).
alter table public.sms_credit_entries
  add column amount numeric(14,2) check (amount > 0),
  add column currency_code text check (currency_code ~ '^[A-Z]{3}$'),
  add column reference text check (char_length(btrim(reference)) between 1 and 120);

-- As in 20261128100000, plus the amount and the reference.
create or replace function app.platform_sms_top_up(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $$
declare
  v_tenant  uuid := app.platform_sms_tenant(p);
  v_credits integer := app.platform_sms_credits(p);
  v_note    text := app.platform_sms_note(p);
  v_key     uuid := nullif(p ->> 'request_key', '')::uuid;
  v_entry   public.sms_credit_entries%rowtype;
  v_amount  numeric := round(nullif(btrim(p ->> 'amount'), '')::numeric, 2);
  v_ref     text := left(nullif(btrim(p ->> 'reference'), ''), 120);
begin
  if v_amount is not null and (v_amount <= 0 or v_amount > 99999999) then
    perform app.admin_fail('value_invalid', 'Not valid.', '22023');
  end if;
  if app.has_card_number(concat_ws(' | ', v_ref, v_note)) then
    perform app.admin_fail('card_number', 'Never record a card number. Give the payment reference only.', '22023');
  end if;
  if v_key is null then
    perform app.admin_fail('value_invalid', 'Not valid.', '22023');
  end if;
  select * into v_entry from public.sms_credit_entries e where e.tenant_id = v_tenant and e.request_key = v_key;
  if not found then
    begin
      insert into public.sms_credit_entries (tenant_id, entry_kind, credits, note, platform_user_id, request_key, amount, currency_code, reference)
      values (v_tenant, 'top_up', v_credits, v_note, auth.uid(), v_key, v_amount,
              case when v_amount is not null then (select o.currency_code from app.plan_on(v_tenant, app.tenant_today(v_tenant)) o) end, v_ref)
      returning * into v_entry;
    exception when unique_violation then
      -- The same form saved twice at the same moment: the first save added the credits.
      select * into v_entry from public.sms_credit_entries e where e.tenant_id = v_tenant and e.request_key = v_key;
    end;
  end if;
  return jsonb_build_object('entry_id', v_entry.id,
                            'balance', (select s.balance_credits from public.sms_settings s where s.tenant_id = v_tenant));
end;
$$;

-- Two entries of one action keep their order in the log (§24.8: newest first).
alter table public.platform_activity_log alter column created_at set default clock_timestamp();

-- The open session behind a token, with its clock moved on and the database acting as that person.
create function app.console_enter(p_token_hash text, p_ip inet, p_device text) returns app_auth.console_sessions
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_s app_auth.console_sessions%rowtype := app.console_live(p_token_hash, array['open']);
begin
  if v_s.id is null then return v_s; end if;
  update app_auth.console_sessions set last_seen_at = now() where id = v_s.id;
  update app_auth.sessions set last_seen_at = now() where session_id = v_s.session_id;
  perform app.auth_act_as_session(v_s.session_id);
  perform app.auth_note_visitor_ip(p_ip);
  perform set_config('app.console_device', left(coalesce(p_device, ''), 200), true);
  return v_s;
end;
$$;

-- ---------------------------------------------------------------------------
-- 1. Reads
-- ---------------------------------------------------------------------------
-- The main table (§24.6): one row per company, these columns only.
create function app.console_companies(p_args jsonb) returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  c_page   constant int := 25;
  v_q      text := nullif(btrim(p_args ->> 'q'), '');
  v_status text := nullif(p_args ->> 'status', '');
  v_plan   text := nullif(p_args ->> 'plan', '');
  v_days   int := case when p_args ->> 'ending' = '30' then 30 end;
  v_page   int := greatest(1, coalesce((p_args ->> 'page')::int, 1));
  v_like   text := '%' || replace(replace(replace(coalesce(v_q, ''), '\', '\\'), '%', '\%'), '_', '\_') || '%';
begin
  return (
    with base as (
      select t.id, t.display_name, t.organisation_id, s.status, p.name as plan, s.paid_until, app.tenant_today(t.id) as today
      from public.tenants t
      left join public.tenant_subscriptions s on s.tenant_id = t.id
      left join public.plans p on p.id = s.plan_id
      where (v_q is null or t.display_name ilike v_like or t.organisation_id like replace(v_like, ' ', ''))
        and (v_status is null or s.status = v_status)
        and (v_plan is null or p.plan_key = v_plan)
    ), terms as (
      -- The running term; when none runs today, the last one that ended, else the first one to come.
      select b.*, cur.term_start, coalesce(cur.term_end, b.paid_until) as term_end, nxt.next_term, beg.since
      from base b
      left join lateral (
        select x.term_start, x.term_end from public.subscription_terms x
        where x.tenant_id = b.id and x.status = 'active'
        order by case when b.today between x.term_start and x.term_end then 0 when x.term_end < b.today then 1 else 2 end,
                 case when x.term_end < b.today then x.term_end end desc, x.term_start
        limit 1) cur on true
      left join lateral (
        select jsonb_build_object('term_start', x.term_start, 'term_end', x.term_end) as next_term from public.subscription_terms x
        where x.tenant_id = b.id and x.status = 'active' and x.term_start > greatest(b.today, cur.term_end)
        order by x.term_start limit 1) nxt on true
      left join lateral (
        select min(x.term_start) as since from public.subscription_terms x where x.tenant_id = b.id and x.status = 'active') beg on true
    ), picked as (
      select * from terms where v_days is null or (term_end between today and today + v_days and status is distinct from 'removed')
    )
    select jsonb_build_object(
      'total', (select count(*) from picked),
      'page', v_page, 'page_size', c_page,
      'rows', coalesce((
        select jsonb_agg(jsonb_build_object(
          'name', q.display_name, 'organisation_id', q.organisation_id, 'status', q.status, 'plan', q.plan,
          'term_start', q.term_start, 'term_end', q.term_end, 'today', q.today, 'next_term', q.next_term,
          'subscriber_since', q.since,
          'latest_payment', (
            select jsonb_build_object('paid_on', y.paid_on) from public.subscription_payments y
            where y.tenant_id = q.id and y.entry_kind = 'payment'
              and not exists (select 1 from public.subscription_payments z where z.tenant_id = q.id and z.reverses_payment_id = y.id)
            order by y.paid_on desc, y.created_at desc limit 1)) order by q.n)
        from (select k.*, row_number() over (order by (k.status is not distinct from 'removed'), k.term_end nulls last, lower(k.display_name), k.id) as n from picked k) q
        where q.n > (v_page - 1) * c_page and q.n <= v_page * c_page), '[]'))
  );
end;
$$;

create function app.console_payments(p_tenant uuid) returns jsonb
language sql stable security definer
set search_path = ''
as $$
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', y.id, 'kind', y.entry_kind, 'paid_on', y.paid_on, 'amount', y.amount::text,
    'currency', coalesce(y.currency_code, (select p.currency_code from public.tenant_subscriptions s join public.plans p on p.id = s.plan_id where s.tenant_id = y.tenant_id)),
    'method', y.method, 'reference', y.reference, 'plan', y.plan_name, 'period_from', y.period_from, 'period_to', y.period_to, 'note', y.note,
    'recorded_by', (select pa.full_name from public.platform_admins pa where pa.user_id = y.recorded_by_user_id), 'recorded_at', y.created_at,
    'status', case when y.entry_kind = 'reversal' then 'reversal'
                   when exists (select 1 from public.subscription_payments z where z.tenant_id = y.tenant_id and z.reverses_payment_id = y.id) then 'reversed'
                   else 'recorded' end) order by y.paid_on desc, y.created_at desc), '[]')
  from public.subscription_payments y where y.tenant_id = p_tenant
$$;

-- One company's subscription and settings. Counts only where today's /platform shows a count.
create function app.console_company(p_tenant uuid) returns jsonb
language sql stable security definer
set search_path = ''
as $$
  select jsonb_build_object(
    'name', t.display_name, 'legal_name', t.legal_name, 'organisation_id', t.organisation_id, 'created_at', t.created_at,
    'today', app.tenant_today(t.id), 'time_zone', ts.time_zone, 'currency_code', ts.currency_code, 'phone_country_code', ts.phone_country_code,
    'sign_in_method', ts.sign_in_method, 'idle_sign_out_minutes', ts.idle_sign_out_minutes, 'is_own_password_change_allowed', ts.is_own_password_change_allowed,
    'status', s.status, 'status_changed_at', s.status_changed_at, 'plan', p.name, 'plan_key', p.plan_key, 'billing_cycle', s.billing_cycle,
    'pending_plan', (select n.name from public.plans n where n.id = s.pending_plan_id), 'pending_plan_from', s.pending_plan_from,
    'has_appointments', s.has_appointments_addon, 'paid_until', s.paid_until,
    'branches_used', (select count(*) from public.branches b where b.tenant_id = t.id and b.is_active), 'allowed_branches', s.allowed_branches,
    'extra_branches', case when p.branches_included is not null then greatest(0, s.allowed_branches - p.branches_included) end,
    'extra_branch_due', case when p.branches_included is not null then
      (greatest(0, s.allowed_branches - p.branches_included) * case s.billing_cycle when 'yearly' then p.extra_branch_yearly_price else p.extra_branch_monthly_price end)::text end,
    'plan_currency', p.currency_code,
    'removal_from', (s.removal_scheduled_at + interval '7 days'),
    'removal_days_left', case when s.status = 'scheduled_for_removal'
      then greatest(0, ceil(extract(epoch from s.removal_scheduled_at + interval '7 days' - now()) / 86400))::int end,
    'terms', coalesce((select jsonb_agg(jsonb_build_object('id', x.id, 'plan', x.plan_name, 'term_start', x.term_start, 'term_end', x.term_end) order by x.term_start desc)
                       from public.subscription_terms x where x.tenant_id = t.id and x.status = 'active'), '[]'),
    'history', coalesce((select jsonb_agg(z.h) from (select jsonb_build_object('from', c.from_status, 'to', c.to_status, 'reason', c.reason, 'by', c.changed_by_kind, 'at', c.created_at) as h
                         from public.tenant_status_history c where c.tenant_id = t.id order by c.created_at desc limit 20) z), '[]'),
    'modules', coalesce((select jsonb_agg(jsonb_build_object('key', m.module_key, 'from_plan', m.from_plan, 'state', m.override_state, 'is_on', m.is_on, 'is_required', m.is_required,
                           'reason', (select o.reason from public.tenant_module_overrides o where o.tenant_id = t.id and o.module_key = m.module_key and o.override_state <> 'from_plan')))
                         from public.platform_tenant_modules(t.id) m), '[]'),
    'map_months', coalesce((select jsonb_agg(jsonb_build_object('month', z.month, 'loads', z.loads) order by z.month desc)
                            from (select to_char(mu.used_on, 'YYYY-MM') as month, sum(mu.loads) as loads from public.map_usage mu
                                  where mu.tenant_id = t.id and mu.used_on >= date_trunc('month', app.tenant_today(t.id))::date - interval '11 months' group by 1) z), '[]'),
    'sms', jsonb_build_object(
      'balance', ss.balance_credits, 'last_top_up', ss.last_top_up_credits,
      'is_low', coalesce(ss.last_top_up_credits > 0 and ss.balance_credits * 5 <= ss.last_top_up_credits, false),
      'price', (select pr.price_per_credit::text from public.sms_price pr where pr.tenant_id = t.id order by pr.created_at desc limit 1),
      'usual_price', (select d.price_per_credit::text from public.sms_price_defaults d order by d.created_at desc limit 1),
      'entries', coalesce((select jsonb_agg(z.e) from (select jsonb_build_object('id', c.id, 'kind', c.entry_kind, 'credits', c.signed_credits, 'note', c.note, 'amount', c.amount::text,
                             'currency', c.currency_code, 'reference', c.reference, 'at', c.created_at) as e
                           from public.sms_credit_entries c where c.tenant_id = t.id and c.entry_kind <> 'used' order by c.created_at desc limit 50) z), '[]')))
  from public.tenants t
  left join public.tenant_settings ts on ts.tenant_id = t.id
  left join public.tenant_subscriptions s on s.tenant_id = t.id
  left join public.plans p on p.id = s.plan_id
  left join public.sms_settings ss on ss.tenant_id = t.id
  where t.id = p_tenant
$$;

-- The activity log (§24.8). Only these details are ever shown; anything else stays in the row.
create function app.console_activity(p_page int) returns jsonb
language sql stable security definer
set search_path = ''
as $$
  select jsonb_build_object('page', p_page, 'page_size', 50, 'total', (select count(*) from public.platform_activity_log), 'entries', coalesce(jsonb_agg(z.e), '[]'))
  from (
    select jsonb_build_object('at', l.created_at, 'action', l.action, 'ip', host(l.ip_address), 'device', l.device,
      'who', (select pa.full_name from public.platform_admins pa where pa.user_id = l.actor_user_id),
      'about', (select pa.full_name from public.platform_admins pa where pa.user_id = l.record_id and l.record_type = 'console'),
      'company', (select t.display_name || ' (' || t.organisation_id || ')' from public.tenants t
                  where t.id = coalesce(l.about_tenant_id, case when l.record_type in ('tenants', 'tenant_subscriptions') then l.record_id end)),
      'details', coalesce((select jsonb_object_agg(d.key, d.value) from jsonb_each(coalesce(l.new_values, '{}')) d
        where d.key in ('step', 'reason', 'scope', 'plan_key', 'from', 'allowed_branches', 'on', 'paid_until', 'status', 'module_key', 'state', 'amount', 'price', 'period_to',
                        'term_start', 'term_end', 'credits', 'do', 'user_number', 'left', 'by', 'direction', 'reference', 'during_lock', 'tries') and jsonb_typeof(d.value) <> 'null'), '{}')) as e
    from public.platform_activity_log l
    order by l.created_at desc, l.id desc offset (p_page - 1) * 50 limit 50) z
$$;

create function public.console_read(p_token_hash text, p_ip inet, p_device text, p_what text, p_args jsonb default '{}') returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_s      app_auth.console_sessions%rowtype;
  v_tenant uuid;
  v_out    jsonb;
  v_page   int;
begin
  v_s := app.console_enter(p_token_hash, p_ip, p_device);
  if v_s.id is null then return '{"status": "none"}'; end if;
  p_args := coalesce(p_args, '{}');
  if p_args ? 'org' then
    select t.id into v_tenant from public.tenants t where t.organisation_id = p_args ->> 'org';
  end if;
  v_page := case when p_args ->> 'page' ~ '^[0-9]{1,5}$' then greatest(1, (p_args ->> 'page')::int) else 1 end;
  v_out := case p_what
    when 'home' then app.console_companies(p_args || jsonb_build_object('page', v_page))
      || jsonb_build_object('plans', (select jsonb_agg(jsonb_build_object('key', p.plan_key, 'name', p.name) order by p.sort_order) from public.plans p))
    when 'company' then jsonb_build_object('company', app.console_company(v_tenant),
      'plans', (select jsonb_agg(jsonb_build_object('key', p.plan_key, 'name', p.name) order by p.sort_order) from public.plans p where p.is_active))
    when 'payments' then jsonb_build_object('payments', app.console_payments(v_tenant),
      'company', (select jsonb_build_object('name', t.display_name, 'organisation_id', t.organisation_id) from public.tenants t where t.id = v_tenant))
    when 'plans' then jsonb_build_object(
      'plans', (select jsonb_agg(to_jsonb(p) - array['id', 'updated_by_user_id', 'created_at', 'updated_at'] || jsonb_build_object(
                  'monthly_price', p.monthly_price::text, 'yearly_price', p.yearly_price::text, 'extra_branch_monthly_price', p.extra_branch_monthly_price::text,
                  'extra_branch_yearly_price', p.extra_branch_yearly_price::text,
                  'modules', (select jsonb_agg(jsonb_build_object('key', k.key, 'is_on', coalesce(pm.is_on, false), 'is_required', k.key = any (app.p4_required_module_keys())) order by k.ord)
                              from unnest(app.p4_module_keys()) with ordinality k(key, ord) left join public.plan_modules pm on pm.plan_id = p.id and pm.module_key = k.key)) order by p.sort_order) from public.plans p),
      'sms_price', (select d.price_per_credit::text from public.sms_price_defaults d order by d.created_at desc limit 1))
    when 'sms_texts' then jsonb_build_object('texts', (select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'event', x.event_key, 'language', x.language, 'dlt_id', x.dlt_template_id,
                  'body', x.body, 'is_active', x.is_active, 'created_at', x.created_at) order by x.created_at desc), '[]') from public.sms_templates x))
    when 'activity' then app.console_activity(v_page)
    when 'admins' then jsonb_build_object('admins', (select coalesce(jsonb_agg(jsonb_build_object('id', a.user_id, 'name', pa.full_name) order by pa.full_name), '[]')
                  from app_auth.console_accounts a join public.platform_admins pa on pa.user_id = a.user_id and pa.is_active where a.user_id <> v_s.user_id),
                  'codes_waiting', v_s.staged_codes is not null, 'codes_left', (select count(*) from app_auth.console_backup_codes b where b.user_id = v_s.user_id and b.used_at is null))
    when 'lists' then jsonb_build_object(
      'countries', (select jsonb_agg(jsonb_build_object('code', c.code, 'phone_code', c.phone_code, 'time_zone', c.time_zone, 'currency_code', c.currency_code) order by c.sort_order, c.code) from public.region_countries c),
      'time_zones', (select jsonb_agg(z.name order by z.name) from pg_catalog.pg_timezone_names z where z.name ~ '^(Africa|America|Antarctica|Arctic|Asia|Atlantic|Australia|Europe|Indian|Pacific)/' or z.name = 'UTC'),
      'plans', (select jsonb_agg(jsonb_build_object('key', p.plan_key, 'name', p.name) order by p.sort_order) from public.plans p where p.is_active))
    else '{}' end;
  return v_out || jsonb_build_object('status', 'open', 'fresh', coalesce(v_s.second_step_at > now() - interval '5 minutes', false),
                                     'product_id', (select i.product_id from public.product_identity i));
end;
$$;

-- ---------------------------------------------------------------------------
-- 2. Changes
-- ---------------------------------------------------------------------------
-- Help for one person of one company (§24.6: no list; §10.3: the company sees it in its own trail).
create function app.console_support(p_session uuid, p_ip inet, p_tenant uuid, p_values jsonb) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_do     text := p_values ->> 'do';
  v_reason text := nullif(btrim(p_values ->> 'reason'), '');
  v_number text := regexp_replace(coalesce(p_values ->> 'user_number', ''), '[ -]', '', 'g');
  v_staff  uuid;
  v_out    jsonb;
begin
  if v_reason is null or char_length(v_reason) not between 5 and 300 then return '{"outcome": "reason_needed"}'; end if;
  select sp.id into v_staff from public.staff_profiles sp where sp.tenant_id = p_tenant and sp.user_number = v_number;
  if v_staff is null then return '{"outcome": "person_not_found"}'; end if;
  if v_do in ('unblock', 'suspend', 'unsuspend', 'disable', 'reenable', 'force_password', 'cancel_force_password', 'sign_out_everywhere', 'link') then
    v_out := public.access_action(p_session, p_ip, v_do, v_staff, v_reason);
  elsif v_do = 'reset_two_factor' then
    perform public.platform_two_factor_reset(p_session, p_ip, v_staff, v_reason);
  else
    return '{"outcome": "invalid"}';
  end if;
  perform app.log_activity(p_tenant, 'access.staff.helped', 'staff_profiles', v_staff, null, null, jsonb_build_object('action', v_do, 'reason', v_reason));
  perform app.log_platform_activity('console.support.used', 'staff_profiles', v_staff, null,
    jsonb_build_object('do', v_do, 'user_number', v_number, 'reason', v_reason));
  if v_do = 'link' then
    return jsonb_build_object('outcome', 'ok', 'token', v_out ->> 'token', 'expires_at', v_out ->> 'expires_at');
  end if;
  return '{"outcome": "ok"}';
end;
$$;

create function public.console_action(p_token_hash text, p_ip inet, p_device text, p_action text, p_org text, p_values jsonb default '{}') returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  c_wide   constant text[] := array['set_sms_default', 'set_plan', 'add_template', 'switch_template', 'onboard', 'reset_admin'];
  v_s      app_auth.console_sessions%rowtype;
  v_tenant uuid;
  v_out    jsonb;
  v_user   uuid;
  v_hint   text;
  v_unique text;
begin
  v_s := app.console_enter(p_token_hash, p_ip, p_device);
  if v_s.id is null then return '{"outcome": "signed_out"}'; end if;
  if v_s.second_step_at is null or v_s.second_step_at <= now() - interval '5 minutes' then return '{"outcome": "second_step"}'; end if;
  p_values := coalesce(p_values, '{}') - 'tenant_id';
  if not (p_action = any (c_wide)) then
    select t.id into v_tenant from public.tenants t where t.organisation_id = regexp_replace(coalesce(p_org, ''), '[ -]', '', 'g');
    if v_tenant is null then return '{"outcome": "not_found"}'; end if;
    perform set_config('app.console_tenant', v_tenant::text, true);
  end if;

  begin
    if p_action in ('change_plan', 'set_override', 'set_branches', 'set_appointments', 'set_state', 'record_payment', 'reverse_payment', 'set_sms_price', 'remove',
                    'set_sms_default', 'set_plan') then
      if p_action = 'record_payment' and app.has_card_number(concat_ws(' | ', p_values ->> 'method', p_values ->> 'reference', p_values ->> 'note')) then
        return '{"outcome": "card_number"}';
      end if;
      return public.platform_tenant_action(v_s.session_id, p_ip, p_action, v_tenant, p_values);
    elsif p_action in ('add_term', 'change_term') then
      return app.platform_term_action(p_action, v_tenant, p_values);
    elsif p_action in ('top_up', 'correct', 'add_template', 'switch_template') then
      v_out := public.platform_sms_action(v_s.session_id, p_ip, p_action,
        p_values || case when v_tenant is null then '{}' else jsonb_build_object('tenant_id', v_tenant) end);
      perform app.log_platform_activity('console.sms.' || p_action, case when v_tenant is null then 'sms_templates' else 'sms_credit_entries' end, null, null,
        p_values - array['body', 'request_key', 'entry_id', 'template_id']);
      return '{"outcome": "ok"}';
    elsif p_action = 'save_settings' then
      if not exists (select 1 from public.region_countries c where c.currency_code = p_values ->> 'currency_code')
         or not exists (select 1 from public.region_countries c where c.phone_code = p_values ->> 'phone_country_code')
         or not exists (select 1 from pg_catalog.pg_timezone_names z where z.name = p_values ->> 'time_zone') then
        return '{"outcome": "region"}';
      end if;
      perform public.platform_save_tenant_settings(v_s.session_id, p_ip, v_tenant, p_values);
      perform app.log_platform_activity('console.company.settings_saved', 'tenants', v_tenant, null, null);
      return '{"outcome": "ok"}';
    elsif p_action = 'support' then
      return app.console_support(v_s.session_id, p_ip, v_tenant, p_values);
    elsif p_action = 'onboard' then
      v_out := public.platform_onboard_tenant(v_s.session_id, p_ip, p_values);
      -- The one-time link and nothing personal goes back to the page.
      return jsonb_strip_nulls(jsonb_build_object('outcome', v_out ->> 'outcome', 'repeat', v_out -> 'repeat', 'token', v_out ->> 'token', 'expires_at', v_out ->> 'expires_at',
        'company', v_out ->> 'company', 'organisation_id', (select t.organisation_id from public.tenants t where t.id = (v_out ->> 'tenant_id')::uuid)));
    elsif p_action = 'reset_admin' then
      if char_length(btrim(coalesce(p_values ->> 'reason', ''))) not between 5 and 300 then return '{"outcome": "reason_needed"}'; end if;
      select a.user_id into v_user from app_auth.console_accounts a join public.platform_admins pa on pa.user_id = a.user_id and pa.is_active
      where a.user_id = (p_values ->> 'admin')::uuid;
      if v_user is null then return '{"outcome": "not_found"}'; end if;
      if v_user = v_s.user_id then return '{"outcome": "self"}'; end if;
      perform app.console_start_set_up(v_user);
      perform app.log_console(v_s.user_id, 'console.admin.reset', p_device, jsonb_build_object('reason', btrim(p_values ->> 'reason')), v_user);
      return '{"outcome": "ok"}';
    end if;
    return '{"outcome": "invalid"}';
  exception
    when unique_violation then
      get stacked diagnostics v_unique = constraint_name;
      if v_unique = 'staff_profiles_email_key' then return '{"outcome": "email_in_use"}'; end if;
      raise;
    -- A refusal by one of the checked functions, as a word the page can explain. Nothing was saved.
    when raise_exception or insufficient_privilege or invalid_parameter_value or check_violation or invalid_text_representation
         or numeric_value_out_of_range or datetime_field_overflow or invalid_datetime_format or not_null_violation then
      get stacked diagnostics v_hint = pg_exception_hint;
      return jsonb_build_object('outcome', case when v_hint ~ '^[a-z_]{2,40}$' then v_hint when p_action = 'support' then 'not_possible' else 'invalid' end);
  end;
end;
$$;

do $$
declare f record;
begin
  for f in select p.oid::regprocedure as sig, n.nspname from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid = p.pronamespace
           where (n.nspname = 'app' and p.proname in ('console_enter', 'console_companies', 'console_payments', 'console_company', 'console_activity', 'console_support'))
              or (n.nspname = 'public' and p.proname in ('console_read', 'console_action')) loop
    execute format('revoke execute on function %s from public, anon, authenticated, service_role', f.sig);
    if f.nspname = 'public' then execute format('grant execute on function %s to service_role', f.sig); end if;
  end loop;
end;
$$;
