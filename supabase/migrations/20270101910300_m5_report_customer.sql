-- M5, reports: one customer's full record as one file (report 16, DL-5813). Several small tables in one
-- report. Records merged into this customer are part of it. Every table follows its own part of
-- HomeDesk: orders, money, loyalty, complaints and ratings of locations where the reader does not have
-- that part are left out. The money tables need "View money reports", complaints "Handle complaints".

create function app.report_section(p_key text, p_columns jsonb, p_rows jsonb, p_totals jsonb default '{}'::jsonb) returns jsonb
language sql
immutable
set search_path = ''
as $$
  select jsonb_build_object('key', p_key, 'columns', p_columns, 'rows', coalesce(p_rows, '[]'::jsonb),
                            'count', jsonb_array_length(coalesce(p_rows, '[]'::jsonb)), 'totals', p_totals)
$$;
-- '["day:date", "what:choice:pay_later_kind"]' as the columns of an answer.
create function app.report_section_columns(p_columns text[]) returns jsonb
language sql
immutable
set search_path = ''
as $$
  select jsonb_agg(jsonb_strip_nulls(jsonb_build_object('key', split_part(c, ':', 1), 'type', split_part(c, ':', 2),
                                                        'choice', nullif(split_part(c, ':', 3), ''))) order by n)
  from unnest(p_columns) with ordinality x(c, n)
$$;

-- Every payment of these customers: of their orders, and for memberships they bought without one.
create function app.report_customer_payment_ids(p_tenant_id uuid, p_customer_ids uuid[]) returns table (id uuid)
language sql
stable
security definer
set search_path = ''
as $$
  select p.id from public.jobs j join public.payments p on p.tenant_id = j.tenant_id and p.job_id = j.id
  where j.tenant_id = p_tenant_id and j.customer_id = any (p_customer_ids)
  union
  select p.id from public.customer_memberships m join public.payments p on p.tenant_id = m.tenant_id and p.customer_membership_id = m.id
  where m.tenant_id = p_tenant_id and m.customer_id = any (p_customer_ids)
$$;

create function app.report_customer_sections(p_customer_id uuid) returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_tenant   uuid := app.current_tenant_id();
  v_c        public.customers;
  v_ids      uuid[];
  v_branches uuid[];
  v_all      uuid[] := app.report_branch_ids('customer_360');
  v_names    jsonb;
  v_mask     boolean;
  v_tz       text;
  v_out      jsonb := '[]'::jsonb;
begin
  select * into v_c from public.customers c where c.tenant_id = v_tenant and c.id = p_customer_id and c.status = 'active';
  if v_c.id is null or app.permission_scope('customers.view') is distinct from 'full' then
    return null;
  end if;
  v_ids := array(select c.id from public.customers c where c.tenant_id = v_tenant and (c.id = v_c.id or c.merged_into_customer_id = v_c.id));
  v_names := app.report_names(v_tenant);
  select coalesce((to_jsonb(ts) ->> 'mask_phones')::boolean, false), coalesce(ts.time_zone, 'Asia/Kolkata') into v_mask, v_tz from public.tenant_settings ts where ts.tenant_id = v_tenant;

  v_out := v_out || app.report_section('details',
    app.report_section_columns('{name:customer,phone:phone,other_phone:phone,born:date,found_by:choice:customer_source,vip:choice:yes_no,since:date}'),
    jsonb_build_array(jsonb_build_array(v_c.name, app.report_phone(v_c.mobile, v_mask), app.report_phone(v_c.alternate_phone, v_mask),
      v_c.date_of_birth, v_c.source, case when v_c.is_vip then 'yes' else 'no' end, (v_c.created_at at time zone v_tz)::date)));

  v_out := v_out || app.report_section('people', app.report_section_columns('{name:customer,relation:text}'),
    (select jsonb_agg(jsonb_build_array(p.name, p.relation) order by p.created_at) from public.customer_people p
     where p.tenant_id = v_tenant and p.customer_id = any (v_ids) and p.erased_at is null));

  v_out := v_out || app.report_section('addresses', app.report_section_columns('{address:text,landmark:text,postal_code:text,main:choice:yes_no}'),
    (select jsonb_agg(jsonb_build_array(a.address_text, a.landmark, a.pin_code, case when a.is_default then 'yes' else 'no' end) order by a.created_at)
     from public.customer_addresses a where a.tenant_id = v_tenant and a.customer_id = any (v_ids) and a.deleted_at is null and a.erased_at is null));

  v_branches := array(select unnest(v_all) except select unnest(app.area_off_branch_ids('jobs')));
  v_out := v_out || app.report_section('orders',
    app.report_section_columns('{order:order,entered:datetime,branch:branch,workspace:name,stage:name,completed:datetime,cancelled:datetime}'),
    (select jsonb_agg(jsonb_build_array(o.job_number, o.created_at, v_names ->> o.branch_id::text, v_names ->> o.workspace_id::text,
                                        v_names ->> o.stage_id::text, o.completed_at, o.cancelled_at) order by o.created_at desc, o.job_number)
     from app.fig_orders o where o.tenant_id = v_tenant and o.customer_id = any (v_ids) and o.branch_id = any (v_branches)));

  if app.has_permission('insights.view_money_reports') then
    v_branches := array(select unnest(v_all) except select unnest(app.area_off_branch_ids('money')));
    v_out := v_out || app.report_section('bills', app.report_section_columns('{day:date,order:order,number:text,what:choice:bill_kind,amount:money,reason:text}'),
      (select jsonb_agg(jsonb_build_array(r.business_date, j.job_number, r.invoice_number, r.row_kind, r.amount, r.reason) order by r.created_at desc, r.id)
       from public.jobs j join public.invoice_rows r on r.tenant_id = j.tenant_id and r.job_id = j.id
       where j.tenant_id = v_tenant and j.customer_id = any (v_ids) and j.branch_id = any (v_branches)),
      (select jsonb_build_object('amount', coalesce(sum(r.amount), 0))
       from public.jobs j join public.invoice_rows r on r.tenant_id = j.tenant_id and r.job_id = j.id
       where j.tenant_id = v_tenant and j.customer_id = any (v_ids) and j.branch_id = any (v_branches)));
    v_out := v_out || app.report_section('payments', app.report_section_columns('{day:date,order:order,what:choice:payment_kind,mode:name,amount:money,reason:text}'),
      (select jsonb_agg(jsonb_build_array(p.business_date, j.job_number, p.kind, v_names ->> p.payment_mode_id::text, p.signed_amount, p.reason) order by p.created_at desc, p.payment_id)
       from app.fig_payments p left join public.jobs j on j.tenant_id = p.tenant_id and j.id = p.job_id
       where p.tenant_id = v_tenant and p.payment_id in (select x.id from app.report_customer_payment_ids(v_tenant, v_ids) x) and p.branch_id = any (v_branches)),
      (select jsonb_build_object('amount', coalesce(sum(p.signed_amount), 0))
       from app.fig_payments p
       where p.tenant_id = v_tenant and p.payment_id in (select x.id from app.report_customer_payment_ids(v_tenant, v_ids) x) and p.branch_id = any (v_branches)));
    v_out := v_out || app.report_section('wallet', app.report_section_columns('{day:date,wallet:choice:wallet_bucket,what:choice:wallet_kind,amount:money,reason:text}'),
      (select jsonb_agg(jsonb_build_array(e.business_date, e.bucket, e.entry_kind, e.signed_amount, e.reason) order by e.created_at desc, e.id)
       from public.wallet_entries e where e.tenant_id = v_tenant and e.customer_id = any (v_ids) and e.branch_id = any (v_branches)));
  end if;

  if app.module_on(v_tenant, 'loyalty') then
    v_branches := array(select unnest(v_all) except select unnest(app.area_off_branch_ids('loyalty')));
    v_out := v_out || app.report_section('points', app.report_section_columns('{day:date,what:choice:points_kind,points:decimal,expires:date,reason:text}'),
      (select jsonb_agg(jsonb_build_array(e.business_date, e.entry_kind, e.signed_points, e.expires_on, e.reason) order by e.created_at desc, e.id)
       from public.point_entries e where e.tenant_id = v_tenant and e.customer_id = any (v_ids) and e.branch_id = any (v_branches)),
      (select jsonb_build_object('points', coalesce(sum(e.signed_points), 0))
       from public.point_entries e where e.tenant_id = v_tenant and e.customer_id = any (v_ids) and e.branch_id = any (v_branches)));
  end if;

  v_branches := array(select unnest(v_all) intersect select unnest(app.branch_ids_with('jobs.manage_complaints')));
  v_out := v_out || app.report_section('complaints', app.report_section_columns('{day:datetime,number:order,order:order,reason:name,state:choice:redo_state,note:text}'),
    (select jsonb_agg(jsonb_build_array(k.created_at, k.complaint_number, j.job_number, v_names ->> k.category_id::text, k.status, k.description) order by k.created_at desc, k.id)
     from public.complaints k left join public.jobs j on j.tenant_id = k.tenant_id and j.id = k.job_id
     where k.tenant_id = v_tenant and k.customer_id = any (v_ids) and k.branch_id = any (v_branches)));

  if app.can_view_ratings() then
    v_branches := array(select unnest(v_all) except select unnest(app.area_off_branch_ids('messages')));
    v_out := v_out || app.report_section('ratings', app.report_section_columns('{day:datetime,order:order,lowest:decimal,comment:text}'),
      (select jsonb_agg(jsonb_build_array(r.created_at, j.job_number, r.lowest_stars, r.comment) order by r.created_at desc, r.id)
       from public.jobs j join public.ratings r on r.tenant_id = j.tenant_id and r.job_id = j.id
       where j.tenant_id = v_tenant and j.customer_id = any (v_ids) and j.branch_id = any (v_branches)));
  end if;

  v_out := v_out || app.report_section('notes', app.report_section_columns('{day:datetime,note:text,by:person}'),
    (select jsonb_agg(jsonb_build_array(n.created_at, n.body, case when n.created_by is not null then coalesce(v_names ->> n.created_by::text, '') end) order by n.created_at desc, n.id)
     from public.customer_notes n where n.tenant_id = v_tenant and n.customer_id = any (v_ids) and n.deleted_at is null and n.erased_at is null));

  return jsonb_build_object('customer_name', v_c.name, 'sections', v_out,
                            'count', (select sum((s ->> 'count')::integer) from jsonb_array_elements(v_out) s));
end;
$$;
revoke all on function app.report_section(text, jsonb, jsonb, jsonb), app.report_section_columns(text[]), app.report_customer_payment_ids(uuid, uuid[]), app.report_customer_sections(uuid)
  from public, anon, authenticated, service_role;
