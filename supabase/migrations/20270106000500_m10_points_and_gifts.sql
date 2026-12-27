-- M10: what a customer is about to lose, and what a customer was given (DL-6418, DL-6419). No record is changed.
--   1. A message template "Points expiring", and the list of customers who lose points in the next 7 days.
--   2. The vouchers given as a welcome reward or for a late delivery, with their code, on the customer's page
--      and on the next order.
-- Nothing is sent by itself: a person opens WhatsApp with the words ready.
set local lock_timeout = '5s';

create or replace function pg_temp.swap(p_function regprocedure, p_from text, p_to text) returns void language plpgsql as $$
declare
  v_def   text := pg_get_functiondef(p_function);
  v_found integer := (length(v_def) - length(replace(v_def, p_from, ''))) / length(p_from);
begin
  if v_found <> 1 then
    raise exception 'points and gifts: % has "%" % times, expected once', p_function, p_from, v_found;
  end if;
  execute replace(v_def, p_from, p_to);
end;
$$;

-- ------------------------------------------------------------------ 1. points that are about to end
alter table public.message_templates drop constraint message_templates_when_used_check;
alter table public.message_templates add constraint message_templates_when_used_check
  check (when_used in ('job_received', 'dispatched_tracking', 'completed_rating', 'verification_needed', 'cancelled',
                       'pay_later_reminder', 'plan_confirmed', 'plan_ended', 'points_expiring', 'custom'));

-- This message is about a customer, not about an order: it has its own two placeholders and none of an order.
select pg_temp.swap('app.tg_message_templates_validate()', 'begin
', 'begin
  if new.when_used = ''points_expiring'' then
    v_allowed := array[''customer name'', ''customer label'', ''workspace'', ''branch trade name'', ''branch phone'', ''points'', ''expiry date''];
  end if;
');
drop trigger message_templates_validate on public.message_templates;
create trigger message_templates_validate before insert or update of message_text, when_used on public.message_templates
  for each row execute function app.tg_message_templates_validate();

-- It is not one of the messages of an order.
select pg_temp.swap('public.messaging_job_panel(uuid)', 'and t.workspace_id = v_job.workspace_id and t.is_active',
  'and t.workspace_id = v_job.workspace_id and t.is_active and t.when_used <> ''points_expiring''');
select pg_temp.swap('app.msg_open_template(uuid, uuid)', '''plan_ended'');', '''plan_ended'', ''points_expiring'');');

-- The points of one customer that end within 7 days, with the words for WhatsApp from the company's own template:
-- that of the workspace of the newest order, else of the first workspace that has one. Without a template the
-- screen uses its own words. The number and the words only for somebody who may see the customer.
create function app.points_expiry_reminder(p_tenant_id uuid, p_customer_id uuid) returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_today  date := app.tenant_today(p_tenant_id);
  v_family uuid[] := app.customer_family_ids(p_tenant_id, p_customer_id);
  v_cust   public.customers;
  v_job    public.jobs;
  v_branch public.branches;
  v_tpl    public.message_templates;
  v_points numeric;
  v_on     date;
  v_rs     jsonb;
  v_text   text;
  v_seen   boolean := app.can_view_customer(p_customer_id);
  v_said   record;
begin
  select sum(b.left_points), min(b.expires_on) into v_points, v_on
  from app.points_batches(p_tenant_id, p_customer_id) b
  where b.left_points > 0 and b.expires_on between v_today and v_today + 7;
  if coalesce(v_points, 0) <= 0 then
    return null;
  end if;
  select * into v_cust from public.customers c where c.tenant_id = p_tenant_id and c.id = p_customer_id;
  if v_seen and v_cust.mobile is not null then
    select * into v_job from public.jobs j where j.tenant_id = p_tenant_id and j.customer_id = any (v_family)
    order by j.created_at desc, j.id desc limit 1;
    select t.* into v_tpl from public.message_templates t
    join public.workspaces w on w.tenant_id = t.tenant_id and w.id = t.workspace_id
    where t.tenant_id = p_tenant_id and t.when_used = 'points_expiring' and t.is_active and w.is_active
    order by (t.workspace_id = v_job.workspace_id) desc nulls last, w.sort_order, w.id limit 1;
    if v_tpl.id is not null then
      select * into v_branch from public.branches b where b.tenant_id = p_tenant_id
        and b.id = coalesce(v_job.branch_id, v_cust.preferred_branch_id,
                            (select x.id from public.branches x where x.tenant_id = p_tenant_id and x.is_active order by x.created_at, x.id limit 1));
      v_rs := app.regional_for(p_tenant_id, v_branch.id);
      v_text := app.msg_fill(v_tpl.message_text, jsonb_build_object(
        'customer name', coalesce(v_cust.name, ''),
        'customer label', (select ts.customer_label_singular from public.tenant_settings ts where ts.tenant_id = p_tenant_id),
        'workspace', (select w.display_name from public.workspaces w where w.tenant_id = p_tenant_id and w.id = v_tpl.workspace_id),
        'branch trade name', v_branch.trade_name,
        'branch phone', v_branch.phone,
        'points', regexp_replace(app.fmt_number(v_points, v_rs), '[.,]00$', ''),
        'expiry date', app.fmt_date(v_on, v_rs))) ->> 'text';
    end if;
  end if;
  select l.created_at, l.actor_display_name into v_said from public.activity_log l
  where l.tenant_id = p_tenant_id and l.record_type = 'customers' and l.record_id = p_customer_id
    and l.action = 'loyalty.points.reminded' and l.created_at > now() - interval '8 days'
  order by l.created_at desc limit 1;
  return jsonb_build_object('points', v_points, 'on', v_on,
    'number', case when v_seen then ltrim(v_cust.mobile, '+') end,
    'text', v_text, 'reminded_at', v_said.created_at, 'reminded_by', v_said.actor_display_name);
end;
$$;
revoke all on function app.points_expiry_reminder(uuid, uuid) from public, anon, authenticated;
comment on function app.points_expiry_reminder(uuid, uuid) is
  'Points of one customer that end within 7 days, the WhatsApp words for it and the last reminder (DL-6418). The caller checks who asks.';

select pg_temp.swap('public.points_customer(uuid)', '    ''expiring'', (
      select jsonb_build_object(''points'', sum(b.left_points), ''on'', min(b.expires_on))
      from app.points_batches(v_tenant, p_customer_id) b
      where b.left_points > 0 and b.expires_on between v_today and v_today + 7
      having sum(b.left_points) > 0),', '    ''expiring'', app.points_expiry_reminder(v_tenant, p_customer_id),');

-- The customers who lose points in the next 7 days, the first to lose them first. For people who see points and
-- every customer. At most 200 at a time; the total says how many there are.
create function public.points_expiring() returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
  v_today  date;
begin
  if v_tenant is null or not coalesce(app.can_read_loyalty(), false) or app.permission_scope('customers.view') is distinct from 'full'
     or not app.module_on(v_tenant, 'loyalty') then
    return null;
  end if;
  v_today := app.tenant_today(v_tenant);
  return (
    with b as (
      select e.customer_id, e.expires_on,
             e.points + coalesce((select sum(m.signed_points) from public.point_entries m
                                  where m.tenant_id = e.tenant_id and m.batch_id = e.id), 0) as left_points
      from public.point_entries e
      where e.tenant_id = v_tenant and e.batch_id is null and e.expires_on between v_today and v_today + 7
    ),
    who as (
      select h.id, h.name, min(b.expires_on) as ends_on
      from b
      join public.customers c on c.tenant_id = v_tenant and c.id = b.customer_id
      join public.customers h on h.tenant_id = v_tenant and h.id = coalesce(c.merged_into_customer_id, c.id)
      where b.left_points > 0 and h.status = 'active'
      group by h.id, h.name
    ),
    top as (select w.* from who w order by w.ends_on, w.name, w.id limit 200)
    select jsonb_build_object(
      'total', (select count(*) from who),
      'customers', coalesce(jsonb_agg(jsonb_build_object('id', t.id, 'name', coalesce(t.name, ''))
                                      || app.points_expiry_reminder(v_tenant, t.id) order by t.ends_on, t.name, t.id), '[]'::jsonb))
    from top t);
end;
$$;
revoke all on function public.points_expiring() from public, anon;
grant execute on function public.points_expiring() to authenticated, service_role;
comment on function public.points_expiring() is
  'Customers who lose points within 7 days, for a reminder that a person sends (Phase 3 section 4.2, DL-6418).';

-- A person opened WhatsApp with the reminder: the list says so, so that nobody reminds the customer twice.
create function app.points_note_reminder(p_args jsonb) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_caller   record;
  v_customer uuid := nullif(p_args ->> 'customer_id', '')::uuid;
  v_what     jsonb;
begin
  select * into v_caller from app.jobs_caller();
  if not coalesce(app.can_read_loyalty(), false) or v_customer is null or not app.can_view_customer(v_customer) then
    perform app.jobs_fail('not_allowed', 'You cannot see this customer''s points.', '42501');
  end if;
  if not exists (select 1 from public.customers c where c.tenant_id = v_caller.tenant_id and c.id = v_customer and c.status = 'active') then
    perform app.jobs_fail('not_found', 'Customer not found.', 'P0002');
  end if;
  v_what := app.points_expiry_reminder(v_caller.tenant_id, v_customer);
  if v_what is null then
    perform app.jobs_fail('nothing_expires', 'No points of this customer end within 7 days.');
  end if;
  perform app.log_activity(v_caller.tenant_id, 'loyalty.points.reminded', 'customers', v_customer, null, null,
                           jsonb_build_object('points', v_what -> 'points', 'expires_on', v_what -> 'on'));
  return '{}'::jsonb;
end;
$$;
revoke all on function app.points_note_reminder(jsonb) from public, anon, authenticated;
select pg_temp.swap('public.points_action(uuid, inet, text, jsonb)', '    when ''correct'' then v_out := app.points_correct(v);',
  '    when ''correct'' then v_out := app.points_correct(v);
    when ''note_reminder'' then v_out := app.points_note_reminder(v);');

-- ------------------------------------------------------------------ 2. vouchers that were given to a customer
-- Two things give a voucher: a referral (the new customer's reward) and a late delivery. Each is good for one
-- use. A voucher that was switched off, has ended, was used since, or whose sale was cut to nothing is not here.
create function app.customer_gifts(p_tenant_id uuid, p_customer_id uuid) returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_family uuid[] := app.customer_family_ids(p_tenant_id, p_customer_id);
begin
  return coalesce((
    with given as (
      select r.new_customer_voucher_id as voucher_id, 'referral' as reason, r.rewarded_at as given_at, r.rewarded_job_id as job_id
      from public.referrals r
      where r.tenant_id = p_tenant_id and r.new_customer_id = any (v_family) and r.status = 'rewarded'
        and r.new_customer_voucher_id is not null
        and app.money_job_invoice_amount(p_tenant_id, r.rewarded_job_id) > 0
      union all
      select c.voucher_id, 'late', c.decided_at, c.job_id
      from public.compensations c
      where c.tenant_id = p_tenant_id and c.customer_id = any (v_family) and c.kind = 'voucher' and c.status = 'given'
    ),
    -- The newest gifts of a voucher are the ones still there: one is gone for each use since the first of them.
    placed as (
      select g.*, row_number() over (partition by g.voucher_id order by g.given_at desc, g.job_id) as n,
             count(*) over (partition by g.voucher_id) - (
               select coalesce(sum(case when u.entry_kind = 'use' then 1 else -1 end), 0) from public.voucher_uses u
               where u.tenant_id = p_tenant_id and u.voucher_id = g.voucher_id and u.customer_id = any (v_family)
                 and u.created_at > (select min(f.given_at) from given f where f.voucher_id = g.voucher_id)) as open_ones
      from given g
    )
    select jsonb_agg(jsonb_build_object(
             'voucher_id', v.id, 'name', v.name, 'kind', v.kind, 'value', v.value_amount, 'max_discount', v.max_discount_amount,
             'min_invoice', v.min_invoice_amount, 'valid_to', v.valid_to,
             'code', case when v.how_applied = 'code' then v.code end,
             'reason', p.reason, 'given_at', p.given_at, 'job_id', p.job_id, 'job_number', j.job_number)
           order by v.valid_to, p.given_at)
    from placed p
    join public.vouchers v on v.tenant_id = p_tenant_id and v.id = p.voucher_id
    left join public.jobs j on j.tenant_id = p_tenant_id and j.id = p.job_id
    cross join lateral app.voucher_totals(v.tenant_id, v.id, v_family) t
    where p.n <= p.open_ones and v.is_active and v.valid_to > now() and not v.is_coupon
      and (v.audience <> 'vip' or app.customer_is_vip(p_tenant_id, p_customer_id))
      and (v.per_customer_limit is null or t.customer_uses < v.per_customer_limit)
      and (v.uses_limit is null or t.uses < v.uses_limit)), '[]'::jsonb);
end;
$$;
revoke all on function app.customer_gifts(uuid, uuid) from public, anon, authenticated;
comment on function app.customer_gifts(uuid, uuid) is
  'Vouchers given to one customer (welcome reward, late delivery) that can still be used once each (DL-6419). The caller checks who asks.';

create function public.customer_gifts(p_customer_id uuid) returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
begin
  if v_tenant is null or not coalesce(app.can_read_loyalty(), false) or not app.can_view_customer(p_customer_id)
     or not app.module_on(v_tenant, 'loyalty')
     or not exists (select 1 from public.customers c where c.tenant_id = v_tenant and c.id = p_customer_id) then
    return null;
  end if;
  return app.customer_gifts(v_tenant, p_customer_id);
end;
$$;
revoke all on function public.customer_gifts(uuid) from public, anon;
grant execute on function public.customer_gifts(uuid) to authenticated, service_role;
comment on function public.customer_gifts(uuid) is
  'The vouchers a customer was given and can still use, for the customer''s page (Phase 3 sections 7 and 8.3, DL-6419).';

-- On an order: the open order shows what the customer may still use here, the finished one what it gave.
select pg_temp.swap('public.vouchers_for_job(uuid)', '    ''has_code_vouchers'', exists (', '    ''gifts'', case when not app.module_on(v_tenant, ''loyalty'') then ''[]''::jsonb else (
      select coalesce(jsonb_agg(g order by n), ''[]''::jsonb)
      from jsonb_array_elements(app.customer_gifts(v_tenant, v_job.customer_id)) with ordinality x(g, n)
      join public.vouchers gv on gv.tenant_id = v_tenant and gv.id = (g ->> ''voucher_id'')::uuid
      where case when v_job.completed_at is null then app.voucher_may_apply(gv) and app.voucher_fits_job(gv, v_job) is null
                 else app.can_read_loyalty() and g ->> ''job_id'' = v_job.id::text end) end,
    ''has_code_vouchers'', exists (');

drop function pg_temp.swap(regprocedure, text, text);
