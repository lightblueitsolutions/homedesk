-- M4B, card TC-P22M4-08 (DL-5916, DL-5917). The search at the top finds orders by order number and by bill
-- number (Phase 1 sections 6.1 and 6.5), for everybody, each within what they may see anyway.
-- No table changes, no row changes; two indexes so that a part of a number is found at once.

create index jobs_number_trgm_idx on public.jobs using gin (lower(job_number) extensions.gin_trgm_ops);
create index invoice_rows_number_trgm_idx on public.invoice_rows using gin (lower(invoice_number) extensions.gin_trgm_ops)
  where invoice_number is not null;

create function public.find_orders(p_query text, p_limit integer default 20) returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
  v_q      text := lower(btrim(coalesce(p_query, '')));
  v_like   text;
  v_limit  integer := least(greatest(coalesce(p_limit, 20), 1), 50);
  v_out    jsonb;
begin
  if app.current_staff_id() is null then
    return null;
  end if;
  if v_q !~ '[[:alnum:]]' or char_length(v_q) > 60 then
    return jsonb_build_object('rows', '[]'::jsonb, 'has_more', false);
  end if;
  v_like := replace(replace(replace(v_q, '\', '\\'), '%', '\%'), '_', '\_');
  -- Fewer than three letters or digits would match half the orders: they count only as the whole number.
  if char_length(regexp_replace(v_q, '[^[:alnum:]]', '', 'g')) >= 3 then
    v_like := '%' || v_like || '%';
  end if;
  with seen as (
    select (select app.queue_branch_ids())::uuid[] as jobs_at, (select app.my_job_ids_for('jobs'))::uuid[] as jobs_mine,
           (select app.money_branch_ids())::uuid[] as money_at, (select app.my_job_ids_for('money'))::uuid[] as money_mine
  ), hits as (
    select j.id, null::text as bill, lower(j.job_number) = v_q as is_exact
    from public.jobs j where j.tenant_id = v_tenant and lower(j.job_number) like v_like
    union all
    -- A bill number is money: it finds an order only for people who may see its bill. A trip has one bill
    -- for all its orders.
    select j.id, r.invoice_number, lower(r.invoice_number) = v_q
    from public.invoice_rows r
    join public.jobs j on j.tenant_id = v_tenant and (j.id = r.bill_id or j.trip_id = r.bill_id)
    cross join seen s
    where r.tenant_id = v_tenant and lower(r.invoice_number) like v_like
      and (j.branch_id = any (s.money_at) or j.id = any (s.money_mine))
  ), found as (
    select h.id, bool_or(h.is_exact) as is_exact, string_agg(distinct h.bill, ', ') as bills
    from hits h group by h.id
  ), mine as (
    select f.is_exact, f.bills, j.*
    from found f join public.jobs j on j.tenant_id = v_tenant and j.id = f.id cross join seen s
    where j.branch_id = any (s.jobs_at) or j.id = any (s.jobs_mine)
    order by f.is_exact desc, j.created_at desc, j.id
    limit v_limit + 1
  ), numbered as (
    select m.*, row_number() over (order by m.is_exact desc, m.created_at desc, m.id) as n from mine m
  )
  select jsonb_build_object(
    'has_more', (select count(*) > v_limit from numbered),
    'rows', coalesce(jsonb_agg(jsonb_build_object(
      'id', m.id, 'job_number', m.job_number, 'bill_numbers', m.bills, 'workspace_name', w.display_name, 'branch_name', b.name,
      'stage_name', st.name, 'is_pending_lead', m.is_pending_lead, 'is_cancelled', m.cancelled_at is not null,
      'is_completed', m.completed_at is not null, 'needs_text', m.needs_text, 'requested_on', m.requested_on,
      'customer_name', c.name) order by m.n), '[]'))
  into v_out
  from numbered m
  join public.workspaces w on w.tenant_id = v_tenant and w.id = m.workspace_id
  join public.branches b on b.tenant_id = v_tenant and b.id = m.branch_id
  left join public.workspace_stages st on st.tenant_id = v_tenant and st.id = m.stage_id
  left join public.customers c on c.tenant_id = v_tenant and c.id = m.customer_id
    and (app.can_view_customer(c.id) or c.id = any ((select app.own_customer_ids())::uuid[]))
  where m.n <= v_limit;
  return v_out;
end;
$$;
revoke all on function public.find_orders(text, integer) from public, anon;
grant execute on function public.find_orders(text, integer) to authenticated, service_role;
