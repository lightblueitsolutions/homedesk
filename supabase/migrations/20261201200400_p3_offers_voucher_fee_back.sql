-- Phase 3 step 7, re-review 2 B2 of PR 73 (DL-1440): vouchers (PR 82) put the delivery fee back
-- when a free-delivery voucher is removed or its job is cancelled. If free delivery already covers a
-- live order of the bill, the fee must stay off (section 8.1), so nothing is put back. Before this,
-- the delivery_fees_free_delivery trigger refused the fee-back row and the whole removal, or the
-- whole job cancel, was rolled back.
--
-- Same as app.voucher_fee_back in 20261130400000, every line kept; only the free delivery check
-- (with the per-customer locks the fee trigger takes, in the same order) is added before the insert.
-- Any later redefinition of app.voucher_fee_back must keep this check.

create or replace function app.voucher_fee_back(p_use public.voucher_uses) returns void
language plpgsql security definer
set search_path = ''
as $$
declare
  v_job      public.jobs;
  v_bill     uuid;
  v_cur      public.delivery_fees;
  v_customer uuid;
begin
  select * into v_job from public.jobs j where j.tenant_id = p_use.tenant_id and j.id = p_use.job_id;
  v_bill := coalesce(v_job.trip_id, v_job.id);
  if exists (select 1 from public.jobs j where j.tenant_id = v_job.tenant_id and (j.id = v_bill or j.trip_id = v_bill)
                                          and j.completed_at is not null) then
    return;
  end if;
  perform app.money_lock_branch(v_job.branch_id);
  select * into v_cur from public.delivery_fees f
  where f.tenant_id = v_job.tenant_id and f.bill_id = v_bill order by f.created_at desc, f.id desc limit 1;
  if v_cur.id is null or v_cur.is_customer_paying then
    return;
  end if;
  -- Free delivery covers the bill: the fee stays off (DL-1440).
  for v_customer in
    select distinct j.customer_id from public.jobs j
    where j.tenant_id = v_job.tenant_id and (j.id = v_bill or j.trip_id = v_bill) and j.cancelled_at is null
    order by 1
  loop
    perform app.offers_lock_free_delivery(v_job.tenant_id, v_customer);
  end loop;
  if app.offers_bill_free_delivery(v_job.tenant_id, v_bill) then
    return;
  end if;
  insert into public.delivery_fees (tenant_id, branch_id, job_id, bill_id, is_customer_paying, amount, reason,
                                    business_date, request_key, created_at, created_by)
  values (v_job.tenant_id, v_job.branch_id, v_job.id, v_bill, true, p_use.discount_amount, 'Free delivery voucher removed',
          app.money_open_date(v_job.tenant_id, v_job.branch_id), md5(p_use.id::text || ':fee-back')::uuid,
          greatest(clock_timestamp(), v_cur.created_at + interval '1 microsecond'),
          coalesce(case when app.current_tenant_id() = p_use.tenant_id then app.current_staff_id() end, p_use.created_by));
end;
$$;

revoke execute on function app.voucher_fee_back(public.voucher_uses) from public, anon, authenticated;
