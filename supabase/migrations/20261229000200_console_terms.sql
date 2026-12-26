-- Product Admin Console, part 3: subscription terms (standard 8.1 §24.7). Cards TC-P24M12-04, -05.
-- The standard's "subscriptions" table (one row per term) is public.subscription_terms. Its "payments"
-- table is the existing public.subscription_payments, which now also says which term, which plan and
-- which currency. public.tenant_subscriptions stays: one row per company for its state, branches and
-- "paid until": once a company has terms that is the end of the last one, or the end date from before
-- its first term while that is later (DL-5610).
-- Changes no existing row.

create table public.subscription_terms (
  id          uuid primary key default gen_random_uuid(),
  tenant_id   uuid not null references public.tenants (id) on delete restrict,
  plan_id     uuid references public.plans (id) on delete restrict,
  plan_name   text not null check (char_length(plan_name) between 2 and 60),
  term_start  date not null,
  term_end    date not null,
  status      text not null default 'active' check (status in ('active', 'cancelled')),
  created_at  timestamptz not null default now(),
  created_by  uuid,
  updated_at  timestamptz,
  unique (tenant_id, id),
  check (term_end >= term_start),
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict
);
comment on table public.subscription_terms is
  'One row per subscription term of a company (standard 8.1 §24.7). "Subscriber since" is the earliest start.';
-- The end date a company had before its first term. It comes back when the last term is cancelled, and
-- terms entered for older years never move the end date before it (DL-5610).
alter table public.tenant_subscriptions add column end_before_terms date;
comment on column public.tenant_subscriptions.end_before_terms is
  'What paid_until was when the company got its first term. Empty for a company that began with a term.';

create index subscription_terms_tenant_idx on public.subscription_terms (tenant_id, term_start);
create index subscription_terms_plan_idx on public.subscription_terms (plan_id);
create index subscription_terms_created_by_idx on public.subscription_terms (tenant_id, created_by);

create trigger subscription_terms_row_defaults before insert or update on public.subscription_terms
  for each row execute function app.tg_row_defaults();
create trigger subscription_terms_refuse_delete before delete on public.subscription_terms
  for each row execute function app.tg_refuse_change();
create trigger subscription_terms_refuse_truncate before truncate on public.subscription_terms
  for each statement execute function app.tg_refuse_change();
create trigger subscription_terms_activity after insert or update on public.subscription_terms
  for each row execute function app.tg_activity_log('platform.subscription_term');

-- Two terms of one company never share a day. The first one keeps the end date from before it; a
-- company being created in this very transaction had none.
create function app.tg_subscription_terms_overlap() returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  -- One change at a time per company.
  perform 1 from public.tenant_subscriptions s where s.tenant_id = new.tenant_id for update;
  if new.status = 'active' and exists (
    select 1 from public.subscription_terms t
    where t.tenant_id = new.tenant_id and t.id <> new.id and t.status = 'active'
      and t.term_start <= new.term_end and t.term_end >= new.term_start) then
    raise exception 'Two terms of one company cannot overlap.' using errcode = '23P01';
  end if;
  if tg_op = 'INSERT' and not exists (select 1 from public.subscription_terms t where t.tenant_id = new.tenant_id and t.status = 'active') then
    update public.tenant_subscriptions s set end_before_terms = case when t.created_at < now() then s.paid_until end
    from public.tenants t where t.id = s.tenant_id and s.tenant_id = new.tenant_id;
  end if;
  return new;
end;
$$;
create trigger subscription_terms_overlap before insert or update of term_start, term_end, status on public.subscription_terms
  for each row execute function app.tg_subscription_terms_overlap();

alter table public.subscription_terms enable row level security;
revoke all on public.subscription_terms from public, anon, authenticated, service_role;
grant select on public.subscription_terms to authenticated;
create policy subscription_terms_select on public.subscription_terms for select to authenticated
  using ((tenant_id = (select app.current_tenant_id()) and (select app.is_owner())) or (select app.is_super_admin()));

alter table public.subscription_payments
  add column term_id uuid,
  add column plan_name text check (char_length(plan_name) between 2 and 60),
  add column currency_code text check (currency_code ~ '^[A-Z]{3}$'),
  add constraint subscription_payments_term_fkey foreign key (tenant_id, term_id)
    references public.subscription_terms (tenant_id, id) on delete restrict;
create index subscription_payments_term_idx on public.subscription_payments (tenant_id, term_id);

-- The plan a company is on, on a given day (a downgrade may be waiting for its date).
create function app.plan_on(p_tenant uuid, p_day date, out plan_id uuid, out plan_name text, out currency_code text)
language sql stable security definer
set search_path = ''
as $$
  select p.id, p.name, p.currency_code
  from public.tenant_subscriptions s
  join public.plans p on p.id = case when s.pending_plan_from <= p_day then s.pending_plan_id else s.plan_id end
  where s.tenant_id = p_tenant
$$;

-- The term a paid period belongs to. Inside a term: that term. Running past the end of the last term
-- before it: that term is made longer. Otherwise: a new term.
create function app.term_for_period(p_tenant uuid, p_from date, p_to date) returns uuid
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_last public.subscription_terms%rowtype;
  v_id   uuid;
begin
  perform 1 from public.tenant_subscriptions s where s.tenant_id = p_tenant for update;
  select * into v_last from public.subscription_terms t
  where t.tenant_id = p_tenant and t.status = 'active' and t.term_start <= p_to
  order by t.term_start desc limit 1;
  if v_last.id is not null and v_last.term_end >= p_from then
    if v_last.term_end < p_to then
      update public.subscription_terms set term_end = p_to where id = v_last.id;
    end if;
    return v_last.id;
  end if;
  insert into public.subscription_terms (tenant_id, plan_id, plan_name, term_start, term_end)
  select p_tenant, o.plan_id, o.plan_name, p_from, p_to from app.plan_on(p_tenant, p_from) o
  returning id into v_id;
  return v_id;
end;
$$;

-- A payment card number: 13 to 19 digits, starting as cards do, with the right check digit. Spaces,
-- dashes of any length, dots, slashes, commas and underscores between the digits do not hide it. Days are taken out first: two of them
-- side by side have 16 digits too.
create function app.has_card_number(p_text text) returns boolean
language plpgsql immutable
set search_path = ''
as $$
declare
  v_text  text := translate(coalesce(p_text, ''), U&'\2010\2011\2012\2013\2014\2015\2212\00A0\2007\2009\202F_,' || E'\t\r\n', '-------         ');
  v_parts text[];
  v_run   text;
  v_sizes text;
  v_sum   int;
  v_d     int;
begin
  v_text := regexp_replace(v_text, '\m(19|20)[0-9]{2}([-./]?)(0[1-9]|1[0-2])\2(0[1-9]|[12][0-9]|3[01])\M', '|', 'g');
  v_text := regexp_replace(v_text, '\m(0?[1-9]|[12][0-9]|3[01])([-./])(0?[1-9]|1[0-2])\2(19|20)[0-9]{2}\M', '|', 'g');
  for v_parts in select regexp_split_to_array(m[1], '[ ./-]+') from regexp_matches(v_text, '([0-9](?:[ ./-]{0,3}[0-9]){12,})', 'g') m loop
    for a in 1..cardinality(v_parts) loop
      for b in a..cardinality(v_parts) loop
        v_run := array_to_string(v_parts[a:b], '');
        exit when char_length(v_run) > 19;
        continue when char_length(v_run) < 13 or v_run !~ '^(2[2-7]|[3-6]|8[12])';
        -- Part of a longer row of numbers counts only when it is grouped as cards are.
        v_sizes := (select string_agg(char_length(x)::text, '') from unnest(v_parts[a:b]) x);
        continue when b - a + 1 < cardinality(v_parts) and v_sizes !~ '^(1[3-9]|444[1-4]|4444[1-3]|46[45])$';
        v_sum := 0;
        for i in 1..char_length(v_run) loop
          v_d := substr(v_run, char_length(v_run) - i + 1, 1)::int;
          if i % 2 = 0 then v_d := v_d * 2; if v_d > 9 then v_d := v_d - 9; end if; end if;
          v_sum := v_sum + v_d;
        end loop;
        if v_sum % 10 = 0 then return true; end if;
      end loop;
    end loop;
  end loop;
  return false;
end;
$$;

create function app.tg_subscription_payments_term() returns trigger
language plpgsql security definer
set search_path = ''
as $$
declare
  v_plan record;
begin
  if app.has_card_number(concat_ws(' | ', new.method, new.reference, new.note)) then
    -- The number itself is never repeated in the message.
    raise exception 'Never record a card number. Give the payment reference only.' using errcode = '23514', hint = 'card_number';
  end if;
  if new.entry_kind = 'reversal' then
    select o.term_id, o.plan_name, o.currency_code into new.term_id, new.plan_name, new.currency_code
    from public.subscription_payments o where o.tenant_id = new.tenant_id and o.id = new.reverses_payment_id;
  else
    new.term_id := app.term_for_period(new.tenant_id, new.period_from, new.period_to);
    select * into v_plan from app.plan_on(new.tenant_id, new.period_from);
    new.plan_name := v_plan.plan_name;
    new.currency_code := v_plan.currency_code;
  end if;
  return new;
end;
$$;
create trigger subscription_payments_term before insert on public.subscription_payments
  for each row execute function app.tg_subscription_payments_term();

-- "Paid until" and the plan are changed in tenant_subscriptions; the terms follow.
create function app.tg_tenant_subscriptions_terms() returns trigger
language plpgsql security definer
set search_path = ''
as $$
declare
  v_last  public.subscription_terms%rowtype;
  v_today date := coalesce(app.tenant_today(new.tenant_id), current_date);
begin
  if new.paid_until is distinct from old.paid_until and new.paid_until is not null then
    select * into v_last from public.subscription_terms t
    where t.tenant_id = new.tenant_id and t.status = 'active' order by t.term_start desc limit 1;
    if v_last.id is null then
      -- A company being created in this very transaction: its first term starts today. For any other
      -- company without terms the start is not known, so none is made up.
      if (select t.created_at = now() from public.tenants t where t.id = new.tenant_id) and new.paid_until >= v_today then
        insert into public.subscription_terms (tenant_id, plan_id, plan_name, term_start, term_end)
        select new.tenant_id, p.id, p.name, v_today, new.paid_until from public.plans p where p.id = new.plan_id;
      end if;
    elsif new.paid_until < v_last.term_end and new.paid_until >= v_last.term_start
       or new.paid_until > v_last.term_end and new.paid_until is distinct from new.end_before_terms then
      -- Made longer only for a new day: the end date from before terms stretches no term.
      update public.subscription_terms set term_end = new.paid_until where id = v_last.id;
    end if;
    -- A sooner end date is meant: the one from before terms does not bring the later day back.
    if new.end_before_terms > new.paid_until then
      update public.tenant_subscriptions s set end_before_terms = new.paid_until where s.tenant_id = new.tenant_id;
    end if;
  end if;
  if (new.plan_id, new.pending_plan_id, new.pending_plan_from) is distinct from (old.plan_id, old.pending_plan_id, old.pending_plan_from) then
    -- The running term has today's plan; a later one has the plan of its first day.
    update public.subscription_terms t set plan_id = o.plan_id, plan_name = o.plan_name
    from public.subscription_terms x cross join lateral app.plan_on(x.tenant_id, greatest(x.term_start, v_today)) o
    where x.id = t.id and t.tenant_id = new.tenant_id and t.status = 'active' and t.term_end >= v_today and t.plan_id is distinct from o.plan_id;
  end if;
  return null;
end;
$$;
create trigger tenant_subscriptions_terms after update of paid_until, plan_id, pending_plan_id, pending_plan_from on public.tenant_subscriptions
  for each row execute function app.tg_tenant_subscriptions_terms();

-- Terms added, corrected or cancelled by the Product Admin. Called by the console's own door only.
create function app.platform_term_action(p_action text, p_tenant uuid, p_values jsonb) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_me     uuid := app.session_user_id();
  v_sub    public.tenant_subscriptions%rowtype;
  v_term   public.subscription_terms%rowtype;
  v_from   date;
  v_to     date;
  v_id     uuid;
  v_reason text := nullif(btrim(p_values ->> 'reason'), '');
  v_today  date := app.tenant_today(p_tenant);
  v_before date;
  v_end    date;
begin
  if not app.is_super_admin() then
    raise exception 'Only the Product Admin can change a term.' using errcode = '42501';
  end if;
  select * into v_sub from public.tenant_subscriptions where tenant_id = p_tenant for update;
  if not found then return jsonb_build_object('outcome', 'not_found'); end if;
  if v_sub.status = 'removed' then return jsonb_build_object('outcome', 'removed'); end if;
  begin
    v_from := (p_values ->> 'term_start')::date;
    v_to := (p_values ->> 'term_end')::date;
    v_id := (p_values ->> 'term_id')::uuid;
  exception when others then return jsonb_build_object('outcome', 'invalid');
  end;
  if p_action <> 'cancel_term' and (v_from is null or v_to is null or v_to < v_from or v_from < '2000-01-01' or v_to > '2100-12-31') then
    return jsonb_build_object('outcome', 'invalid');
  end if;
  if v_reason is null or char_length(v_reason) not between 3 and 300 then return jsonb_build_object('outcome', 'reason_needed'); end if;
  -- A company that runs without an end date would stop at once if all its terms had passed.
  if v_sub.paid_until is null and greatest(v_sub.end_before_terms, case when p_action <> 'cancel_term' then v_to end,
       (select max(t.term_end) from public.subscription_terms t where t.tenant_id = p_tenant and t.status = 'active' and t.id is distinct from v_id)) < v_today then
    return jsonb_build_object('outcome', 'running_first');
  end if;

  begin
    if p_action = 'add_term' then
      insert into public.subscription_terms (tenant_id, plan_id, plan_name, term_start, term_end)
      select p_tenant, o.plan_id, o.plan_name, v_from, v_to from app.plan_on(p_tenant, v_from) o
      returning * into v_term;
      perform app.log_platform_activity('platform.subscription.term_added', 'subscription_terms', v_term.id, null,
        jsonb_build_object('tenant_id', p_tenant, 'term_start', v_from, 'term_end', v_to, 'reason', v_reason));
    elsif p_action = 'change_term' then
      select * into v_term from public.subscription_terms where tenant_id = p_tenant and id = v_id and status = 'active' for update;
      if not found then return jsonb_build_object('outcome', 'not_found'); end if;
      update public.subscription_terms set term_start = v_from, term_end = v_to where id = v_id;
      perform app.log_platform_activity('platform.subscription.term_changed', 'subscription_terms', v_id,
        jsonb_build_object('term_start', v_term.term_start, 'term_end', v_term.term_end),
        jsonb_build_object('tenant_id', p_tenant, 'term_start', v_from, 'term_end', v_to, 'reason', v_reason));
    elsif p_action = 'cancel_term' then
      select * into v_term from public.subscription_terms where tenant_id = p_tenant and id = v_id for update;
      if not found then return jsonb_build_object('outcome', 'not_found'); end if;
      -- The same form a second time (§1.7).
      if v_term.status = 'cancelled' then return jsonb_build_object('outcome', 'ok'); end if;
      -- The company would go on with days nobody paid for between today and the later term.
      if v_today between v_term.term_start and v_term.term_end and exists (
        select 1 from public.subscription_terms t where t.tenant_id = p_tenant and t.status = 'active' and t.term_start > v_term.term_end) then
        return jsonb_build_object('outcome', 'later_term');
      end if;
      -- Money that stands keeps its term: the payment is reversed first.
      if exists (select 1 from public.subscription_payments p where p.tenant_id = p_tenant and p.term_id = v_id and p.entry_kind = 'payment'
                   and not exists (select 1 from public.subscription_payments r where r.tenant_id = p_tenant and r.reverses_payment_id = p.id)) then
        return jsonb_build_object('outcome', 'term_paid');
      end if;
      -- A company that began with a term had no end date before it: without any term it would run for ever.
      if v_sub.end_before_terms is null
         and not exists (select 1 from public.subscription_terms t where t.tenant_id = p_tenant and t.status = 'active' and t.id <> v_id)
         and exists (select 1 from public.subscription_terms t join public.tenants c on c.id = t.tenant_id where t.tenant_id = p_tenant and t.created_at = c.created_at) then
        return jsonb_build_object('outcome', 'first_term');
      end if;
      update public.subscription_terms set status = 'cancelled' where id = v_id;
      perform app.log_platform_activity('platform.subscription.term_cancelled', 'subscription_terms', v_id, jsonb_build_object('status', 'active'),
        jsonb_build_object('tenant_id', p_tenant, 'term_start', v_term.term_start, 'term_end', v_term.term_end, 'reason', v_reason));
    else
      return jsonb_build_object('outcome', 'invalid');
    end if;
  exception when exclusion_violation then
    return jsonb_build_object('outcome', 'overlap');
  end;
  -- The end date is the end of the last term, or the end date from before terms if that is later. A term
  -- that had taken that day over and is made shorter takes it along: the correction is what counts. Not
  -- when it now ends in the past: that is an old term put right, and the company keeps the day it had.
  select s.end_before_terms into v_before from public.tenant_subscriptions s where s.tenant_id = p_tenant;
  if p_action = 'change_term' and v_before between v_term.term_start and v_term.term_end and v_to >= v_today then v_before := least(v_before, v_to); end if;
  select greatest(max(t.term_end), v_before), case when count(*) > 0 then v_before end into v_end, v_before
  from public.subscription_terms t where t.tenant_id = p_tenant and t.status = 'active';
  -- With no term left the old day is the end date again, and is no longer kept apart.
  update public.tenant_subscriptions s set paid_until = v_end, end_before_terms = v_before,
    -- A lower plan that waits for the day after this term moves along with it.
    pending_plan_from = case when s.pending_plan_from = v_term.term_end + 1 and p_action = 'change_term' then v_to + 1
                             when s.pending_plan_from = v_term.term_end + 1 and p_action = 'cancel_term' then coalesce(v_end + 1, v_today)
                             else s.pending_plan_from end,
    updated_by_user_id = v_me, updated_at = now()
  where s.tenant_id = p_tenant;
  return jsonb_build_object('outcome', 'ok');
end;
$$;

-- While the old /platform page is still open: once a company has terms, its "Paid until" box is refused,
-- because the end date follows the terms. Reactivating with a date stays; the last term then ends on it.
-- A payment for days that have passed is refused for a company without an end date: it would stop at once.
-- Three checks are added to the function as it stands (newest text: 20261202800000).
do $$
declare
  v_text text := pg_get_functiondef('public.platform_tenant_action(uuid, inet, text, uuid, jsonb)'::regprocedure);
  v_part record;
begin
  for v_part in select * from (values
    ($a$  if p_action = 'set_paid_until' then$a$,
     $b$
    if exists (select 1 from public.subscription_terms t where t.tenant_id = p_tenant and t.status = 'active') then
      return jsonb_build_object('outcome', 'invalid');
    end if;$b$),
    ($a$if v_to < app.tenant_today(p_tenant) then return jsonb_build_object('outcome', 'paid_until_past'); end if;$a$,
     $b$
        if v_to < (select max(t.term_start) from public.subscription_terms t where t.tenant_id = p_tenant and t.status = 'active') then
          return jsonb_build_object('outcome', 'invalid');
        end if;$b$),
    ($a$    if found then return jsonb_build_object('outcome', 'ok', 'id', v_id, 'repeat', true); end if;$a$,
     $b$
    if v_sub.paid_until is null and v_to < app.tenant_today(p_tenant) then return jsonb_build_object('outcome', 'running_first'); end if;$b$)) as x(found, added) loop
    if array_length(string_to_array(v_text, v_part.found), 1) is distinct from 2 then
      raise exception 'platform_tenant_action is not the text this change was written for.';
    end if;
    v_text := replace(v_text, v_part.found, v_part.found || v_part.added);
  end loop;
  execute v_text;
end;
$$;

-- The terms are part of the money record: kept when a company is removed, never guarded as company data.
create or replace function app.p4_unguarded_tables() returns text[]
language sql immutable
set search_path = ''
as $$
  select array['tenant_subscriptions', 'subscription_terms', 'subscription_payments', 'tenant_module_overrides',
               'tenant_status_history', 'sms_price', 'activity_log', 'map_usage', 'document_views',
               'push_subscriptions', 'notifications', 'announcement_reads', 'rating_viewers']
$$;

-- As in 20261202800000, plus: the terms stay, and the User IDs are retired.
create or replace function app.p4_remove_tenant_data(p_tenant uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $$
declare
  v_tables  text[];
  v_table   text;
  v_users   uuid[];
  v_pass    integer;
  v_done    bigint;
  v_rows    bigint;
  v_failed  integer;
  v_total   bigint := 0;
  v_stuck   text[];
begin
  select coalesce(array_agg(sp.user_id), '{}') into v_users
  from public.staff_profiles sp where sp.tenant_id = p_tenant and sp.user_id is not null;

  insert into app.p4_storage_removals (tenant_id, bucket, path)
  select p_tenant, o.bucket_id, o.name from storage.objects o where o.name like p_tenant::text || '/%'
  on conflict (bucket, path) do nothing;

  delete from app_auth.ai_tokens t using app_auth.ai_grants g where g.id = t.grant_id and g.tenant_id = p_tenant;
  delete from app_auth.ai_call_counts c using app_auth.ai_grants g where g.id = c.grant_id and g.tenant_id = p_tenant;
  delete from app_auth.ai_auth_codes where tenant_id = p_tenant;
  delete from app_auth.ai_grants where tenant_id = p_tenant;
  delete from app_auth.sign_in_codes c using app_auth.sessions s where s.session_id = c.session_id and s.tenant_id = p_tenant;
  delete from app_auth.sign_in_codes where user_id = any (v_users);
  delete from app_auth.sessions where tenant_id = p_tenant or user_id = any (v_users);
  delete from app_auth.one_time_links where tenant_id = p_tenant;
  delete from app.delay_alerts_sent where tenant_id = p_tenant;
  delete from app.money_reminders_sent where tenant_id = p_tenant;
  delete from field_private.job_map_counts where tenant_id = p_tenant;
  delete from app.cash_handover_codes c using public.cash_handover_attempts a
  where a.id = c.attempt_id and a.tenant_id = p_tenant;

  -- User IDs are never used again (standard 8.1 §7.3); the triggers are off below, so it is done here.
  insert into public.retired_user_numbers (user_number)
  select sp.user_number from public.staff_profiles sp where sp.tenant_id = p_tenant and sp.user_number is not null
  on conflict do nothing;

  -- Company tables, in passes: a row another row still points at waits for a later pass. Their
  -- user triggers (append-only rules, guards) are off only inside this transaction.
  select coalesce(array_agg(col.table_name::text order by col.table_name), '{}') into v_tables
    from information_schema.columns col
    join pg_catalog.pg_class c on c.relname = col.table_name and c.relkind = 'r'
    join pg_catalog.pg_namespace n on n.oid = c.relnamespace and n.nspname = 'public'
    where col.table_schema = 'public' and col.column_name = 'tenant_id'
      and col.table_name not in ('tenants', 'tenant_subscriptions', 'subscription_terms', 'subscription_payments',
                                 'tenant_status_history', 'tenant_module_overrides', 'sms_price');
  foreach v_table in array v_tables loop
    execute format('alter table public.%I disable trigger user', v_table);
  end loop;
  for v_pass in 1..30 loop
    v_done := 0;
    v_failed := 0;
    v_stuck := '{}';
    foreach v_table in array v_tables loop
      begin
        execute format('delete from public.%I where tenant_id = $1', v_table) using p_tenant;
        get diagnostics v_rows = row_count;
        v_done := v_done + v_rows;
      exception when foreign_key_violation then
        v_failed := v_failed + 1;
        v_stuck := v_stuck || v_table;
      end;
    end loop;
    v_total := v_total + v_done;
    exit when v_done = 0 and v_failed = 0;
  end loop;
  if v_failed > 0 or v_done > 0 then
    raise exception 'The company''s rows could not all be removed.' using errcode = 'P0001',
      detail = 'Still referenced: ' || array_to_string(v_stuck, ', ');
  end if;

  delete from app_auth.sign_in_state where user_id = any (v_users);
  delete from app_auth.credentials where user_id = any (v_users);
  delete from auth.users u where u.id = any (v_users)
    and not exists (select 1 from public.platform_admins pa where pa.user_id = u.id);
  foreach v_table in array v_tables loop
    execute format('alter table public.%I enable trigger user', v_table);
  end loop;
  return v_total;
end;
$$;

revoke execute on function app.tg_subscription_terms_overlap(), app.plan_on(uuid, date), app.term_for_period(uuid, date, date),
  app.has_card_number(text), app.tg_subscription_payments_term(), app.tg_tenant_subscriptions_terms(),
  app.platform_term_action(text, uuid, jsonb), app.p4_remove_tenant_data(uuid)
  from public, anon, authenticated, service_role;

select app.p4_mirror_support_reads();
