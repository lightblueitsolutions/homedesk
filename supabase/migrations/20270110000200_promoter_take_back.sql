-- Promoter pay that was already paid comes back when the sale is cut to zero (DL-6041, card TC-P22M13-07).
-- The paid line stays. A line below zero stands beside it and is taken off that promoter's next payment: never
-- more than is being paid, and what is left waits for the payment after. The same rule as for staff incentives
-- (DL-6206). Nobody pays in, and nothing that exists is changed. When the sale is put right again, what was
-- not taken yet is dropped, and what was taken is given back with the next payment.

create or replace function pg_temp.swap(p_function regprocedure, p_from text, p_to text) returns void
language plpgsql as $$
declare v_def text := pg_get_functiondef(p_function);
begin
  if (length(v_def) - length(replace(v_def, p_from, ''))) / length(p_from) <> 1 then
    raise exception 'The text to replace in % is not there exactly once.', p_function;
  end if;
  execute replace(v_def, p_from, p_to);
end;
$$;

-- 'pay' is what a promoter earned. 'take_back' takes a paid line back. 'carried' are the two halves of a
-- take-back that did not fit: what was given back at once, and what still waits. 'put_back' returns what was
-- taken when the sale is there again.
alter table public.promoter_pay_lines
  add column line_kind text not null default 'pay',
  add column takes_back_line_id uuid,
  add constraint promoter_pay_lines_line_kind_check check (line_kind in ('pay', 'take_back', 'carried', 'put_back')),
  add constraint promoter_pay_lines_takes_back_check check ((line_kind = 'pay') = (takes_back_line_id is null)),
  add constraint promoter_pay_lines_takes_back_fkey foreign key (tenant_id, takes_back_line_id)
    references public.promoter_pay_lines (tenant_id, id) on delete restrict,
  drop constraint promoter_pay_lines_amount_check,
  add constraint promoter_pay_lines_amount_check check (
    case line_kind when 'pay' then amount > 0
                   when 'put_back' then amount > 0 and status <> 'pending_approval'
                   when 'take_back' then amount < 0 and status <> 'pending_approval'
                   else (amount > 0 and status = 'settled') or (amount < 0 and status <> 'pending_approval') end),
  drop constraint promoter_pay_lines_tenant_id_referral_id_key;
create unique index promoter_pay_lines_one_pay_key on public.promoter_pay_lines (tenant_id, referral_id) where line_kind = 'pay';
-- At most one line of a paid one waits at a time.
create unique index promoter_pay_lines_one_open_key on public.promoter_pay_lines (tenant_id, takes_back_line_id)
  where line_kind <> 'pay' and status = 'approved';
create index promoter_pay_lines_takes_back_idx on public.promoter_pay_lines (tenant_id, takes_back_line_id);
create index promoter_pay_lines_referral_idx on public.promoter_pay_lines (tenant_id, referral_id);

comment on column public.promoter_pay_lines.takes_back_line_id is
  'The paid line this one takes back (DL-6041). Empty for pay.';

-- What a line is and what it takes back never change either.
select pg_temp.swap('app.tg_promoter_pay_lines_guard()', $x$      new.created_at, new.created_by)$x$,
  $x$      new.created_at, new.created_by, new.line_kind, new.takes_back_line_id)$x$);
select pg_temp.swap('app.tg_promoter_pay_lines_guard()', $x$      old.created_at, old.created_by) then$x$,
  $x$      old.created_at, old.created_by, old.line_kind, old.takes_back_line_id) then$x$);

-- A take-back belongs to a paid line of the same promoter and referral, and is never larger than it.
create or replace function app.tg_promoter_pay_lines_take_back()
returns trigger
language plpgsql
security definer
set search_path to ''
as $function$
begin
  if not exists (
    select 1 from public.promoter_pay_lines o
    where o.tenant_id = new.tenant_id and o.id = new.takes_back_line_id and o.line_kind = 'pay' and o.status = 'settled'
      and (o.branch_id, o.referral_id, o.job_id, o.promoter_id) = (new.branch_id, new.referral_id, new.job_id, new.promoter_id)
      and o.staff_id is not distinct from new.staff_id
      and abs(new.amount) <= o.amount) then
    raise exception 'Only pay that was paid is taken back, and never more than it.' using errcode = '23514';
  end if;
  return null;
end;
$function$;
revoke all on function app.tg_promoter_pay_lines_take_back() from public, anon, authenticated;
create trigger promoter_pay_lines_take_back after insert on public.promoter_pay_lines
  for each row when (new.line_kind <> 'pay') execute function app.tg_promoter_pay_lines_take_back();

select pg_temp.swap('app.referral_reward_for_job(public.jobs)', 'on conflict (tenant_id, referral_id) do nothing',
  $x$on conflict (tenant_id, referral_id) where line_kind = 'pay' do nothing$x$);

-- Pay that was taken back is not paid: the usual first-entry rules apply again, as after a rejection (DL-1404).
select pg_temp.swap('app.referral_promoter_paid_on_job(uuid,uuid,uuid)', $x$exists (
    select 1 from public.promoter_pay_lines l
    where l.tenant_id = p_tenant_id and l.job_id = p_job_id and l.staff_id = p_staff_id and l.status <> 'rejected')$x$, $x$coalesce((
    select sum(l.amount) from public.promoter_pay_lines l
    where l.tenant_id = p_tenant_id and l.job_id = p_job_id and l.staff_id = p_staff_id and l.status <> 'rejected'), 0) > 0$x$);

-- First-entry pay that was paid while the promoter pay was taken back comes back too, once that pay stands
-- again: a correction for the next incentive payment, so that one order never pays both (DL-1404).
select pg_temp.swap('app.incentive_job_calc(jsonb,uuid)', $x$       and not exists (select 1 from public.incentive_lines l
                       where l.tenant_id = v_job.tenant_id and l.job_id = v_job.id
                         and l.rule_id = nullif(p_rule ->> 'id', '')::uuid and l.status = 'settled') then$x$,
  $x$       and (exists (select 1 from public.promoter_pay_lines b
                    where b.tenant_id = v_job.tenant_id and b.job_id = v_job.id and b.staff_id = v_job.first_entry_by
                      and b.line_kind = 'take_back')
            or not exists (select 1 from public.incentive_lines l
                       where l.tenant_id = v_job.tenant_id and l.job_id = v_job.id
                         and l.rule_id = nullif(p_rule ->> 'id', '')::uuid and l.status = 'settled')) then$x$);

-- What a promoter keeps of pay that was paid, after the sale of it changed: nothing when the sale is at zero,
-- all of it when there is a sale. Lines that still wait are dropped, and one new line makes up the difference
-- with what was really paid. Called with the job and the referral locked. Says whether anything changed.
create or replace function app.referral_paid_pay_follow(p_tenant_id uuid, p_referral_id uuid, p_is_sale boolean)
returns boolean
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_pay  public.promoter_pay_lines;
  v_net  numeric;
  v_open numeric;
  v_due  numeric;
begin
  -- Locked before the status is read: a payment at the same moment is either finished, or finds this done.
  select * into v_pay from public.promoter_pay_lines l
  where l.tenant_id = p_tenant_id and l.referral_id = p_referral_id and l.line_kind = 'pay' for update;
  if v_pay.id is null or v_pay.status <> 'settled' then
    return false;
  end if;
  perform 1 from public.promoter_pay_lines l
  where l.tenant_id = p_tenant_id and l.takes_back_line_id = v_pay.id order by l.id for update;
  select coalesce(sum(l.amount) filter (where l.status = 'settled'), 0), coalesce(sum(l.amount) filter (where l.status = 'approved'), 0)
    into v_net, v_open
  from public.promoter_pay_lines l
  where l.tenant_id = p_tenant_id and (l.id = v_pay.id or l.takes_back_line_id = v_pay.id);
  v_due := case when p_is_sale then v_pay.amount else 0 end;
  if v_net + v_open = v_due then
    return false;
  end if;
  update public.promoter_pay_lines l
  set status = 'rejected', decided_at = now(), decided_by = null,
      reject_reason = case when p_is_sale then 'The sale was put right again.' else 'The sale was cut to zero.' end
  where l.tenant_id = p_tenant_id and l.takes_back_line_id = v_pay.id and l.status = 'approved';
  if v_net <> v_due then
    insert into public.promoter_pay_lines (tenant_id, branch_id, referral_id, job_id, promoter_id, staff_id, amount, status,
                                           earned_on, decided_at, line_kind, takes_back_line_id)
    values (v_pay.tenant_id, v_pay.branch_id, v_pay.referral_id, v_pay.job_id, v_pay.promoter_id, v_pay.staff_id, v_due - v_net,
            'approved', app.tenant_today(p_tenant_id), now(), case when v_due < v_net then 'take_back' else 'put_back' end, v_pay.id);
  end if;
  return true;
end;
$function$;
revoke all on function app.referral_paid_pay_follow(uuid, uuid, boolean) from public, anon, authenticated;

-- The step after every change of a bill. While Loyalty is off it still settles what was made before (DL-1842).
create or replace function app.referral_take_back_for_job(p_tenant_id uuid, p_job_id uuid)
returns void
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_ref     public.referrals;
  v_batch   public.point_entries;
  v_line    public.promoter_pay_lines;
  v_is_sale boolean;
  v_changed boolean;
  v_before  text;
begin
  select * into v_ref from public.referrals r
  where r.tenant_id = p_tenant_id and r.rewarded_job_id = p_job_id and r.status = 'rewarded'
  for update;
  if v_ref.id is null then
    return;
  end if;
  v_is_sale := app.money_job_invoice_amount(p_tenant_id, p_job_id) > 0;
  v_before := app.loyalty_followup_begin();
  v_changed := app.referral_paid_pay_follow(p_tenant_id, v_ref.id, v_is_sale);
  if not v_is_sale then
    for v_batch in
      select * from public.point_entries e
      where e.tenant_id = p_tenant_id and e.entry_kind = 'referral' and e.batch_id is null
        and e.request_key in (md5('referral-referrer:' || v_ref.id::text)::uuid, md5('referral-new:' || v_ref.id::text)::uuid)
    loop
      -- The points step's own lock and reversal (DL-1032): everything granted that has not already
      -- expired or been taken back. Points the customer spent are taken back too, so the balance goes
      -- below zero, a debt later points pay off (DL-1414). A second cut finds nothing left to take.
      perform app.points_lock(p_tenant_id, v_batch.customer_id);
      perform app.points_reverse_batch(p_tenant_id, v_batch.id, null, p_job_id,
                                       'Referral taken back: the sale was cut to zero.',
                                       md5('referral-take-back:' || v_batch.id::text)::uuid);
    end loop;
    update public.promoter_pay_lines l
    set status = 'rejected', reject_reason = 'The sale was cut to zero.', decided_at = now(), decided_by = null
    where l.tenant_id = p_tenant_id and l.referral_id = v_ref.id and l.line_kind = 'pay'
      and l.status in ('pending_approval', 'approved')
    returning * into v_line;
    v_changed := v_changed or v_line.id is not null;
  end if;
  perform app.loyalty_followup_end(v_before);
  -- A staff promoter's first-entry incentive follows under the usual rules (DL-1404).
  if v_changed and exists (select 1 from public.promoter_pay_lines l
                           where l.tenant_id = p_tenant_id and l.referral_id = v_ref.id and l.staff_id is not null) then
    perform app.incentive_recalc_job(p_job_id, case when v_is_sale then 'Promoter pay made instead' else 'Promoter pay rejected' end);
  end if;
end;
$function$;
drop trigger invoice_rows_referral_take_back on public.invoice_rows;
create trigger invoice_rows_referral_take_back after insert on public.invoice_rows
  for each row when (new.row_kind <> 'no_invoice') execute function app.tg_invoice_rows_referral_take_back();

-- Marking promoter pay settled: what was chosen, less what this promoter still has to give back.
create or replace function app.referrals_settle_lines(p_args jsonb)
returns jsonb
language plpgsql
set search_path to ''
as $function$
declare
  v_caller   record;
  v_line     public.promoter_pay_lines;
  v_minus    public.promoter_pay_lines;
  v_promoter uuid;
  v_note     text := nullif(btrim(coalesce(p_args ->> 'note', '')), '');
  v_now      timestamptz := now();
  v_left     numeric;
  v_paid     numeric := 0;
  v_taken    numeric := 0;
  v_n        integer := 0;
  v_ids      uuid[] := '{}';
  v_asked    uuid[];
  v_total    numeric;
  v_who      uuid[];
  v_jobs     uuid[];
begin
  select * into v_caller from app.jobs_caller();
  if char_length(v_note) > 200 then
    perform app.jobs_fail('note_invalid', 'Keep the note to 200 characters.');
  end if;
  begin
    v_asked := array(select x::uuid from jsonb_array_elements_text(p_args -> 'line_ids') x where x is not null);
    v_total := (p_args ->> 'total')::numeric;
  exception when others then
    perform app.jobs_fail('value_invalid', 'Unknown line or amount.', '22023');
  end;
  if cardinality(v_asked) = 0 then
    perform app.jobs_fail('lines_required', 'Choose 1 to 500 lines.');
  end if;
  -- The order of every pay change: the orders first (a correction of their bill holds them), then the
  -- promoters, so that one promoter is paid once at a time, then the lines.
  select array_agg(distinct l.promoter_id) into v_who from public.promoter_pay_lines l
  where l.tenant_id = v_caller.tenant_id and l.id = any (v_asked);
  select array_agg(distinct l.job_id) into v_jobs from public.promoter_pay_lines l
  where l.tenant_id = v_caller.tenant_id
    and (l.id = any (v_asked) or (l.promoter_id = any (v_who) and l.status = 'approved' and l.amount < 0));
  perform 1 from public.jobs j where j.tenant_id = v_caller.tenant_id and j.id = any (v_jobs) order by j.id for no key update;
  perform 1 from public.promoters p where p.tenant_id = v_caller.tenant_id and p.id = any (v_who) order by p.id for no key update;
  for v_line in select * from app.referrals_load_lines(v_caller.tenant_id, p_args) loop
    if not app.referrals_may_settle(v_line) then
      perform app.jobs_fail('not_allowed', 'You cannot mark this line settled.', '42501');
    end if;
    if v_line.status <> 'approved' then
      perform app.jobs_fail('line_status_changed', 'Only approved lines can be marked settled.');
    end if;
    if v_line.amount < 0 then
      perform app.jobs_fail('nothing_to_pay', 'An amount to take back comes off the next payment by itself.');
    end if;
    update public.promoter_pay_lines l
    set status = 'settled', settled_by = v_caller.staff_id, settled_at = v_now, settle_note = v_note
    where l.tenant_id = v_caller.tenant_id and l.id = v_line.id;
    v_n := v_n + 1;
    v_ids := v_ids || v_line.id;
    v_paid := v_paid + v_line.amount;
  end loop;

  -- What this payer may see of the amounts to take back, the oldest first, up to what is being paid.
  foreach v_promoter in array v_who loop
    select sum(l.amount) into v_left from public.promoter_pay_lines l
    where l.tenant_id = v_caller.tenant_id and l.id = any (v_ids) and l.promoter_id = v_promoter;
    for v_minus in
      select * from public.promoter_pay_lines l
      where l.tenant_id = v_caller.tenant_id and l.promoter_id = v_promoter and l.status = 'approved' and l.amount < 0
      order by l.earned_on, l.created_at, l.id for update
    loop
      exit when v_left <= 0;
      continue when not app.referrals_may_settle(v_minus);
      -- One that appeared while this payment waited for its turn: show the new figure first.
      if not v_minus.job_id = any (v_jobs) then
        perform app.jobs_fail('payment_changed', 'What is to be paid has changed. Look at it again.');
      end if;
      update public.promoter_pay_lines l
      set status = 'settled', settled_by = v_caller.staff_id, settled_at = v_now, settle_note = v_note
      where l.tenant_id = v_caller.tenant_id and l.id = v_minus.id;
      if -v_minus.amount > v_left then
        -- The minus is closed. What did not fit is written once as given back now and once as still to be
        -- taken: the two are equal, so nothing is won or lost.
        insert into public.promoter_pay_lines (tenant_id, branch_id, referral_id, job_id, promoter_id, staff_id, amount, status,
                                               earned_on, decided_at, settled_by, settled_at, settle_note, line_kind,
                                               takes_back_line_id, created_by)
        select v_minus.tenant_id, v_minus.branch_id, v_minus.referral_id, v_minus.job_id, v_minus.promoter_id, v_minus.staff_id,
               x.amount, x.status, v_minus.earned_on, v_now,
               case when x.status = 'settled' then v_caller.staff_id end, case when x.status = 'settled' then v_now end,
               case when x.status = 'settled' then v_note end, 'carried', v_minus.takes_back_line_id, v_caller.staff_id
        from (values (-v_minus.amount - v_left, 'settled'), (v_minus.amount + v_left, 'approved')) x(amount, status);
        v_taken := v_taken + v_left;
        v_left := 0;
      else
        v_taken := v_taken - v_minus.amount;
        v_left := v_left + v_minus.amount;
      end if;
    end loop;
  end loop;

  -- The figure the person saw is the figure that is paid.
  if v_total is not null and v_total <> v_paid - v_taken then
    perform app.jobs_fail('payment_changed', 'What is to be paid has changed. Look at it again.');
  end if;
  return jsonb_build_object('count', v_n, 'total', v_paid - v_taken, 'taken_off', v_taken);
end;
$function$;

-- The list says what a line is; and what is still to be taken off, whatever month is shown.
select pg_temp.swap('public.promoter_pay_list(text,text,boolean)', $x$             'id', l.id, 'amount', l.amount,$x$,
  $x$             'id', l.id, 'kind', l.line_kind, 'promoter_id', l.promoter_id, 'amount', l.amount,$x$);
select pg_temp.swap('public.promoter_pay_list(text,text,boolean)', $x$l.status = 'approved' and app.referrals_may_settle(l))$x$,
  $x$l.status = 'approved' and l.amount > 0 and app.referrals_may_settle(l))$x$);
select pg_temp.swap('public.promoter_pay_list(text,text,boolean)', $x$  return jsonb_build_object('month', to_char(v_first, 'YYYY-MM'), 'lines',$x$,
  $x$  return jsonb_build_object('month', to_char(v_first, 'YYYY-MM'), 'take_backs', coalesce((
    select jsonb_agg(jsonb_build_object('promoter_id', x.promoter_id, 'promoter', x.name, 'amount', x.amount) order by x.name, x.promoter_id)
    from (select l.promoter_id, app.referral_promoter_json(p) ->> 'name' as name, -sum(l.amount) as amount
          from public.promoter_pay_lines l
          join public.promoters p on p.tenant_id = l.tenant_id and p.id = l.promoter_id
          where l.tenant_id = v_tenant and l.status = 'approved' and l.amount < 0
            and case when p_mine then l.staff_id = v_me and v_own else app.referrals_may_settle(l) end
          group by l.promoter_id, app.referral_promoter_json(p) ->> 'name') x), '[]'::jsonb), 'lines',$x$);

drop function pg_temp.swap(regprocedure, text, text);
