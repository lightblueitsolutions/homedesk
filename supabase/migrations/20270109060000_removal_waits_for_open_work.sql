-- "Remove personal details" waits until the open work is done (DL-6048, card TC-P22M13-16; Ibrahim's choice of
-- 27 Dec 2026). While an order is not completed or cancelled, or a lead is still open, the removal is refused and says
-- which ones. Without a name, a number and a place such an order could never be finished.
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

-- The open work of a customer and of the records that were merged into it. A lead with only the customer's number is theirs.
-- While leads are switched off for the company nobody could close one, so it does not count; the removal ends it.
create function app.customer_open_work(p_tenant uuid, p_ids uuid[], p_numbers text[])
returns table (kind text, id uuid, number text, branch_id uuid, owner_staff_id uuid, since timestamptz)
language sql stable set search_path to '' as $$
  select 'order', j.id, j.job_number::text, j.branch_id, null::uuid, j.created_at from public.jobs j
  where j.tenant_id = p_tenant and j.customer_id = any (p_ids) and j.completed_at is null and j.cancelled_at is null
  union all
  select 'lead', l.id, null, l.branch_id, l.owner_staff_id, l.created_at from public.leads l
  where l.tenant_id = p_tenant and l.status in ('new', 'follow_up') and (select app.module_on(p_tenant, 'leads'))
    and (l.customer_id = any (p_ids) or (l.customer_id is null and l.mobile = any (p_numbers)))
  order by 1 desc, 6, 2
$$;
revoke all on function app.customer_open_work(uuid, uuid[], text[]) from public, anon, authenticated;

-- What this person is told of it: the number of each order, or that it is a lead, its location, and whether they can open
-- it. Only of work they may see anyway (the Super Admin: all of it); of the rest only how much there is.
create function app.customer_open_work_seen(p_tenant uuid, p_ids uuid[], p_numbers text[]) returns jsonb
language sql stable set search_path to '' as $$
  with me as materialized (
    select app.is_owner() as is_owner, app.queue_branch_ids() as orders, app.branch_ids_with('leads.import_assign') as leads, app.current_staff_id() as staff_id),
  work as (
    select w.*, b.name as branch_name, me.is_owner,
           coalesce(case w.kind when 'order' then w.branch_id = any (me.orders) else w.branch_id = any (me.leads) or w.owner_staff_id = me.staff_id end, false) as can_open
    from me cross join app.customer_open_work(p_tenant, p_ids, p_numbers) w
    join public.branches b on b.tenant_id = p_tenant and b.id = w.branch_id)
  select jsonb_build_object(
    'work', coalesce(jsonb_agg(jsonb_build_object('kind', kind, 'id', id, 'number', number, 'branch_name', branch_name, 'since', since, 'can_open', can_open)
                               order by kind desc, since, id) filter (where is_owner or can_open), '[]'),
    'not_shown', count(*) filter (where not (is_owner or can_open)))
  from work
$$;
revoke all on function app.customer_open_work_seen(uuid, uuid[], text[]) from public, anon, authenticated;

-- The page asks before the question. Only for a person who may remove details.
create function public.customer_open_work(p_customer_id uuid) returns jsonb
language plpgsql stable security definer set search_path to '' as $$
declare
  v_tenant uuid := app.require_customer_action('customers.anonymise', p_customer_id, null);
  v_ids    uuid[];
begin
  select array_agg(c.id) into v_ids
  from public.customers c where c.tenant_id = v_tenant and (c.id = p_customer_id or c.merged_into_customer_id = p_customer_id);
  return app.customer_open_work_seen(v_tenant, v_ids, app.customer_numbers(v_tenant, v_ids));
end;
$$;
revoke all on function public.customer_open_work(uuid) from public, anon;
grant execute on function public.customer_open_work(uuid) to authenticated, service_role;

select pg_temp.swap('public.anonymise_customer(uuid, text, text)'::regprocedure,
  p_from => $x$  v_counts jsonb;
begin$x$,
  p_to => $x$  v_counts jsonb;
  v_open   text;
  v_seen   jsonb;
begin$x$);
select pg_temp.swap('public.anonymise_customer(uuid, text, text)'::regprocedure,
  p_from => $x$  update public.customer_addresses a
  set address_text = 'Removed'$x$,
  p_to => $x$  -- Refused while there is open work (DL-6048). The customer's row is locked, and a new order waits for that lock.
  v_seen := app.customer_open_work_seen(v_tenant, v_ids, v_numbers);
  select string_agg(x.said, ', ' order by x.place) into v_open from (
    select coalesce(w ->> 'number', 'a lead at ' || (w ->> 'branch_name')) as said, place from jsonb_array_elements(v_seen -> 'work') with ordinality e(w, place)
    union all
    select (v_seen ->> 'not_shown') || ' that you cannot see', 1000000 where (v_seen ->> 'not_shown')::bigint > 0) x;
  if v_open is not null then
    raise exception 'There is still open work: %. Finish or cancel it first.', v_open using errcode = '23514', hint = 'open_work';
  end if;

  update public.customer_addresses a
  set address_text = 'Removed'$x$);

-- An order that is saved at the same moment: it waits for the removal, and is then refused.
create function app.tg_jobs_customer_not_removed() returns trigger
language plpgsql security definer set search_path to '' as $$
declare v_status text;
begin
  select c.status into v_status from public.customers c where c.tenant_id = new.tenant_id and c.id = new.customer_id for key share;
  if v_status = 'anonymised' then
    perform app.jobs_fail('customer_removed', 'This customer was removed. Use another number.');
  end if;
  return new;
end;
$$;
revoke all on function app.tg_jobs_customer_not_removed() from public, anon, authenticated;
create trigger jobs_customer_not_removed before insert on public.jobs
  for each row execute function app.tg_jobs_customer_not_removed();

-- A lead that is saved at the same moment waits too. It is kept, as the lead of somebody new: it names no removed customer.
create function app.tg_leads_customer_not_removed() returns trigger
language plpgsql security definer set search_path to '' as $$
declare v_status text;
begin
  if new.customer_id is not null then
    select c.status into v_status from public.customers c where c.tenant_id = new.tenant_id and c.id = new.customer_id for key share;
    if v_status = 'anonymised' then
      new.customer_id := null;
    end if;
  end if;
  return new;
end;
$$;
revoke all on function app.tg_leads_customer_not_removed() from public, anon, authenticated;
create trigger leads_customer_not_removed before insert on public.leads
  for each row execute function app.tg_leads_customer_not_removed();

-- A redo visit is a new order, so it is not offered either.
select pg_temp.swap('public.complaints_job_panel(uuid)'::regprocedure,
  p_from => $x$j.completed_at is not null and j.cancelled_at is null,$x$,
  p_to => $x$j.completed_at is not null and j.cancelled_at is null
      and app.customer_status(j.tenant_id, j.customer_id) is distinct from 'anonymised',$x$);

drop function pg_temp.swap(regprocedure, text, text);
