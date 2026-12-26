-- M4B, card TC-P22M4-01 (DL-5901..5907). The order page tells the whole story of one order.
-- 1. Staff notes on an order (Phase 1 section 7.4): anyone who may see the order reads and writes them.
-- 2. History with old and new values (sections 7.4, 7.8). The activity log keeps typed words out on
--    purpose, so the old and new words of an order are kept beside the order, for those who may see it.
-- 3. The customer's flags, for the people handling the order.
-- 4. "Other" as the reason to keep an order for later needs words, said plainly (section 7.2).
-- 5. A wrong order photo, verification photo or proof can be taken away (section 7.9).
-- 6. "Do not pay the driver any extra charge" (section 8.2): only when the customer pays no delivery fee.
-- Nothing existing is changed or removed: two new tables, new functions, and small additions to
-- app.jobs_create_entry, app.msg_open_template and public.keyed_action.

-- ---------------------------------------------------------------- 1. staff notes
create table public.job_notes (
  id            uuid primary key default gen_random_uuid(),
  tenant_id     uuid not null references public.tenants (id) on delete restrict,
  branch_id     uuid not null,
  job_id        uuid not null,
  body          text not null check (char_length(body) <= 1000),
  deleted_at    timestamptz,
  deleted_by    uuid,
  delete_reason text check (char_length(btrim(delete_reason)) between 1 and 300),
  erased_at     timestamptz,
  created_at    timestamptz not null default now(),
  created_by    uuid,
  updated_at    timestamptz,
  unique (tenant_id, id),
  check (erased_at is not null or char_length(btrim(body)) >= 1),
  foreign key (tenant_id, branch_id) references public.branches (tenant_id, id) on delete restrict,
  foreign key (tenant_id, job_id) references public.jobs (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  foreign key (tenant_id, deleted_by) references public.staff_profiles (tenant_id, id) on delete restrict
);
comment on table public.job_notes is 'Internal staff notes on one order. Never shown to customers. Deleted ones wait in the recycle bin.';
create index job_notes_job_idx on public.job_notes (tenant_id, job_id, created_at desc);
create index job_notes_branch_idx on public.job_notes (tenant_id, branch_id);
create index job_notes_created_by_idx on public.job_notes (tenant_id, created_by);
create index job_notes_deleted_by_idx on public.job_notes (tenant_id, deleted_by);

-- ---------------------------------------------------------------- 2. old and new values
create table public.job_value_changes (
  id              uuid primary key default gen_random_uuid(),
  tenant_id       uuid not null references public.tenants (id) on delete restrict,
  branch_id       uuid not null,
  job_id          uuid not null,
  -- What changed: words typed on the order, or one of the company's own details.
  what            text not null check (what in ('needs_text', 'requested_window', 'proof_note', 'custom')),
  custom_field_id uuid,
  old_value       text,
  new_value       text,
  reason          text check (char_length(btrim(reason)) between 1 and 300),
  erased_at       timestamptz,
  created_at      timestamptz not null default now(),
  created_by      uuid,
  unique (tenant_id, id),
  check ((what = 'custom') = (custom_field_id is not null)),
  foreign key (tenant_id, branch_id) references public.branches (tenant_id, id) on delete restrict,
  foreign key (tenant_id, job_id) references public.jobs (tenant_id, id) on delete restrict,
  foreign key (tenant_id, custom_field_id) references public.workspace_custom_fields (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict
);
comment on table public.job_value_changes is 'Old and new words of an order for its History, which the activity log leaves out. Added by triggers only.';
create index job_value_changes_job_idx on public.job_value_changes (tenant_id, job_id, created_at);
create index job_value_changes_branch_idx on public.job_value_changes (tenant_id, branch_id);
create index job_value_changes_field_idx on public.job_value_changes (tenant_id, custom_field_id);
create index job_value_changes_created_by_idx on public.job_value_changes (tenant_id, created_by);

alter table public.job_notes enable row level security;
alter table public.job_value_changes enable row level security;
revoke all on public.job_notes, public.job_value_changes from public, anon, authenticated;
grant select on public.job_notes, public.job_value_changes to authenticated;

create policy job_notes_select on public.job_notes for select to authenticated
using ((tenant_id = (select app.current_tenant_id())
        and deleted_at is null
        and exists (select 1 from public.jobs j where j.tenant_id = job_notes.tenant_id and j.id = job_notes.job_id))
       or (select app.is_super_admin()));
create policy job_value_changes_select on public.job_value_changes for select to authenticated
using ((tenant_id = (select app.current_tenant_id())
        and exists (select 1 from public.jobs j where j.tenant_id = job_value_changes.tenant_id and j.id = job_value_changes.job_id)
        and (custom_field_id is null or (select app.has_permission('jobs.view_queue'))
             or exists (select 1 from public.workspace_custom_fields f
                        where f.tenant_id = job_value_changes.tenant_id and f.id = job_value_changes.custom_field_id
                          and f.is_visible_to_field)))
       or (select app.is_super_admin()));

create trigger job_notes_row_defaults before insert or update on public.job_notes
  for each row execute function app.tg_row_defaults();
create trigger job_notes_activity after insert or update on public.job_notes
  for each row execute function app.tg_activity_log('jobs.note', 'body,delete_reason');
create trigger job_value_changes_row_defaults before insert on public.job_value_changes
  for each row execute function app.tg_row_defaults('no_updated_at');

-- A record of the past: it never changes, except that its words go when the customer's details are removed.
create function app.tg_job_value_changes_guard() returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if tg_op = 'UPDATE' and old.erased_at is null and new.erased_at is not null
     and new.old_value is null and new.new_value is null and new.reason is null
     and (to_jsonb(new) - 'old_value' - 'new_value' - 'reason' - 'erased_at')
         = (to_jsonb(old) - 'old_value' - 'new_value' - 'reason' - 'erased_at') then
    return new;
  end if;
  raise exception 'The history of an order cannot be changed.' using errcode = '42501';
end;
$$;
create trigger job_value_changes_guard before update or delete on public.job_value_changes
  for each row execute function app.tg_job_value_changes_guard();
create trigger job_value_changes_refuse_truncate before truncate on public.job_value_changes
  for each statement execute function app.tg_refuse_change();

-- Deleted notes wait in the recycle bin for 90 days, as customer notes do.
alter table public.recycle_bin drop constraint recycle_bin_record_table_check;
alter table public.recycle_bin add constraint recycle_bin_record_table_check
  check (record_table in ('customer_addresses', 'customer_notes', 'attachments', 'job_custom_values', 'job_notes'));
create trigger job_notes_recycle_bin after update of deleted_at on public.job_notes
  for each row execute function app.tg_recycle_bin_register();

-- Once the customer's details are removed for good, no words are kept any more, only the change.
create function app.is_job_erased(p_tenant_id uuid, p_customer_id uuid) returns boolean
language sql stable security definer
set search_path = ''
as $$
  select exists (select 1 from public.customers c
                 where c.tenant_id = p_tenant_id
                   and c.id in (p_customer_id, (select o.merged_into_customer_id from public.customers o
                                                where o.tenant_id = p_tenant_id and o.id = p_customer_id))
                   and c.status = 'anonymised')
$$;

create function app.tg_jobs_value_changes() returns trigger
language plpgsql security definer
set search_path = ''
as $$
declare
  v_erased boolean := app.is_job_erased(new.tenant_id, new.customer_id);
begin
  insert into public.job_value_changes (tenant_id, branch_id, job_id, what, old_value, new_value, created_by, erased_at)
  select new.tenant_id, new.branch_id, new.id, x.what, case when not v_erased then x.old_value end,
         case when not v_erased then x.new_value end,
         (select s.id from public.staff_profiles s where s.tenant_id = new.tenant_id and s.id = app.current_staff_id()),
         case when v_erased then now() end
  from (values ('needs_text', old.needs_text, new.needs_text),
               ('requested_window', old.requested_window, new.requested_window),
               ('proof_note', old.proof_note, new.proof_note)) as x (what, old_value, new_value)
  where x.old_value is distinct from x.new_value;
  return null;
end;
$$;
create trigger jobs_value_changes after update of needs_text, requested_window, proof_note on public.jobs
  for each row execute function app.tg_jobs_value_changes();

create function app.job_custom_value_text(p_row public.job_custom_values) returns text
language sql immutable
set search_path = ''
as $$
  select case when p_row.deleted_at is null then
    coalesce(p_row.value_text, p_row.value_number::text, p_row.value_date::text, p_row.value_bool::text, p_row.value_attachment_id::text) end
$$;
create function app.tg_job_custom_values_changes() returns trigger
language plpgsql security definer
set search_path = ''
as $$
declare
  v_old text := case when tg_op = 'UPDATE' then app.job_custom_value_text(old) end;
  v_new text := app.job_custom_value_text(new);
begin
  if v_old is not distinct from v_new then
    return null;
  end if;
  insert into public.job_value_changes (tenant_id, branch_id, job_id, what, custom_field_id, old_value, new_value, reason, created_by, erased_at)
  select new.tenant_id, j.branch_id, new.job_id, 'custom', new.field_id, case when not e.erased then v_old end,
         case when not e.erased then v_new end,
         case when new.deleted_at is not null and not e.erased then nullif(btrim(new.delete_reason), '') end,
         (select s.id from public.staff_profiles s where s.tenant_id = new.tenant_id and s.id = app.current_staff_id()), case when e.erased then now() end
  from public.jobs j
  cross join lateral (select app.is_job_erased(j.tenant_id, j.customer_id) as erased) e
  where j.tenant_id = new.tenant_id and j.id = new.job_id;
  return null;
end;
$$;
create trigger job_custom_values_changes after insert or update on public.job_custom_values
  for each row execute function app.tg_job_custom_values_changes();

-- When a customer's details are removed for good, the words written about their orders go too
-- (the notes and the old and new words; the fact and the time stay).
create function app.tg_customers_anonymised_orders() returns trigger
language plpgsql security definer
set search_path = ''
as $$
declare
  v_jobs uuid[];
begin
  select array_agg(j.id) into v_jobs from public.jobs j
  where j.tenant_id = new.tenant_id
    and j.customer_id in (select c.id from public.customers c
                          where c.tenant_id = new.tenant_id and (c.id = new.id or c.merged_into_customer_id = new.id));
  update public.job_notes n set body = '', delete_reason = null, erased_at = now()
  where n.tenant_id = new.tenant_id and n.job_id = any (v_jobs) and n.erased_at is null;
  update public.job_value_changes v set old_value = null, new_value = null, reason = null, erased_at = now()
  where v.tenant_id = new.tenant_id and v.job_id = any (v_jobs) and v.erased_at is null;
  -- Why something was taken away can name the customer as well.
  update public.attachments a set delete_reason = null
  where a.tenant_id = new.tenant_id and a.job_id = any (v_jobs) and a.delete_reason <> 'Upload did not finish';
  update public.recycle_bin b set delete_reason = null
  where b.tenant_id = new.tenant_id and b.job_id = any (v_jobs) and b.delete_reason <> 'Upload did not finish';
  return null;
end;
$$;
create trigger customers_anonymised_orders after update of status on public.customers
  for each row when (new.status = 'anonymised' and old.status is distinct from 'anonymised')
  execute function app.tg_customers_anonymised_orders();

-- The typed reason for taking a file away stays out of the activity log, as for notes and details.
drop trigger attachments_activity on public.attachments;
create trigger attachments_activity after insert or update on public.attachments
  for each row execute function app.tg_activity_log('customers.attachment', 'file_name,storage_path,delete_reason');

-- ---------------------------------------------------------------- what the order page shows
-- The newest delivery fee entry of the bill decides (as on the payment panel).
create function app.job_customer_pays_delivery(p_job public.jobs) returns boolean
language sql stable security definer
set search_path = ''
as $$
  select coalesce((select f.is_customer_paying from public.delivery_fees f
                   where f.tenant_id = p_job.tenant_id and f.bill_id = app.money_bill_id(p_job)
                   order by f.created_at desc, f.id desc limit 1), false)
$$;

-- May this person take the file off the order? The one who added it while the order is open; the
-- branch manager and the Owner for as long as they may correct the order (sections 7.8, 7.9), and on a
-- cancelled order at any time.
create function app.job_file_may_remove(p_job public.jobs, p_created_by uuid) returns boolean
language sql stable security definer
set search_path = ''
as $$
  select coalesce(case when app.is_owner() or app.manages_branch(p_job.branch_id)
                       then p_job.cancelled_at is not null or app.jobs_can_edit(p_job)
                       else p_created_by = app.current_staff_id() and p_job.completed_at is null and p_job.cancelled_at is null
                            and app.jobs_can_edit(p_job) end, false)
$$;
create function app.job_note_may_remove(p_branch_id uuid, p_created_by uuid, p_created_at timestamptz) returns boolean
language sql stable security definer
set search_path = ''
as $$
  select coalesce((p_created_by = app.current_staff_id() and p_created_at > now() - interval '24 hours')
                  or app.is_owner() or app.manages_branch(p_branch_id), false)
$$;

-- Every move, edit, file, message, note and money entry of one order, oldest first.
create function app.job_history_rows(p_job public.jobs) returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_all    boolean := app.has_permission('jobs.view_queue');
  v_money  boolean := app.can_see_job_part(p_job.branch_id, p_job.id, 'money');
  v_bill   uuid := app.money_bill_id(p_job);
  v_out    jsonb;
begin
  with names as materialized (select d.id, d.full_name from public.staff_directory() d),
  -- Changes of the order itself, one line per value. Moves, cancelling and the like have their own lines.
  edits as (
    select l.created_at as at, l.created_by as by_id, k.key as what, l.old_values ->> k.key as old_id, l.new_values ->> k.key as new_id, l.id::text as seq
    from public.activity_log l
    cross join lateral jsonb_object_keys(l.new_values) as k (key)
    where l.tenant_id = p_job.tenant_id and l.record_type = 'jobs' and l.record_id = p_job.id and l.old_values is not null
      and k.key in ('needs_text', 'requested_window', 'proof_note', 'requested_on', 'address_id', 'person_id', 'customer_id',
                    'location_kind', 'location_link', 'transport_option_id', 'vehicle_id', 'driver_staff_id', 'external_driver_id',
                    'call_back_on', 'is_urgent')
      -- The words themselves are in job_value_changes from the day this was added.
      and not (k.key in ('needs_text', 'requested_window', 'proof_note')
               and exists (select 1 from public.job_value_changes v
                           where v.tenant_id = p_job.tenant_id and v.job_id = p_job.id and v.what = k.key and v.created_at = l.created_at))
  ),
  lines as (
    select h.created_at as at, h.created_by as by_id, h.id::text as seq, 1 as rank,
           jsonb_build_object('kind', 'stage', 'event', h.event, 'from_stage_id', h.from_stage_id, 'to_stage_id', h.to_stage_id,
                              'reason', h.reason, 'reason_text', h.reason_text) as line
    from public.job_stage_history h where h.tenant_id = p_job.tenant_id and h.job_id = p_job.id
    union all
    select v.created_at, v.created_by, v.id::text, 2,
           jsonb_build_object('kind', 'change', 'what', v.what, 'label', f.label, 'type', coalesce(f.field_type, 'text'),
                              'old', v.old_value, 'new', v.new_value, 'reason', v.reason, 'is_hidden', v.erased_at is not null)
    from public.job_value_changes v
    left join public.workspace_custom_fields f on f.tenant_id = v.tenant_id and f.id = v.custom_field_id
    where v.tenant_id = p_job.tenant_id and v.job_id = p_job.id and (f.id is null or v_all or f.is_visible_to_field)
    union all
    select e.at, e.by_id, e.seq || e.what, 2,
           jsonb_build_object('kind', 'change', 'what', e.what,
             'type', case when e.what in ('requested_on', 'call_back_on') then 'date' when e.what = 'is_urgent' then 'toggle' else 'text' end,
             'old', n.old_name, 'new', n.new_name,
             'is_hidden', e.what in ('needs_text', 'requested_window', 'proof_note', 'location_link'))
    from edits e
    cross join lateral (
      select max(x.name) filter (where x.side = 'old') as old_name, max(x.name) filter (where x.side = 'new') as new_name
      from (select s.side,
              case e.what
                when 'address_id' then (select coalesce(case when a.erased_at is null then a.address_text end, '') from public.customer_addresses a
                                        where a.tenant_id = p_job.tenant_id and a.id = s.v::uuid)
                when 'person_id' then (select p.name from public.customer_people p where p.tenant_id = p_job.tenant_id and p.id = s.v::uuid)
                when 'customer_id' then (select c.name from public.customers c where c.tenant_id = p_job.tenant_id and c.id = s.v::uuid)
                when 'transport_option_id' then (select o.name from public.transport_options o where o.tenant_id = p_job.tenant_id and o.id = s.v::uuid)
                when 'vehicle_id' then (select w.vehicle_number from public.vehicles w where w.tenant_id = p_job.tenant_id and w.id = s.v::uuid)
                when 'external_driver_id' then (select d.name from public.external_drivers d where d.tenant_id = p_job.tenant_id and d.id = s.v::uuid)
                when 'driver_staff_id' then (select nm.full_name from names nm where nm.id = s.v::uuid)
                when 'location_link' then null
                when 'needs_text' then null when 'requested_window' then null when 'proof_note' then null
                else s.v
              end as name
            from (values ('old', e.old_id), ('new', e.new_id)) as s (side, v)) x) n
    union all
    -- Files. An upload that never finished is not a file; a complaint's photo belongs to the complaint. A photo
    -- of the bill is money, and it never goes to the recycle bin: its own row says that it was taken away.
    select a.created_at, a.created_by, a.id::text, 3, jsonb_build_object('kind', 'file', 'what', 'added', 'purpose', a.purpose)
    from public.attachments a
    where a.tenant_id = p_job.tenant_id and a.job_id = p_job.id and a.purpose <> 'complaint_photo'
      and (v_money or a.purpose <> 'invoice_photo')
      and coalesce(a.delete_reason, '') <> 'Upload did not finish'
    union all
    select a.deleted_at, a.deleted_by, a.id::text || 'removed', 4,
           jsonb_build_object('kind', 'file', 'what', 'removed', 'purpose', a.purpose, 'reason', case when a.erased_at is null then a.delete_reason end)
    from public.attachments a
    where v_money and a.tenant_id = p_job.tenant_id and a.job_id = p_job.id and a.purpose = 'invoice_photo' and a.deleted_at is not null
      and coalesce(a.delete_reason, '') <> 'Upload did not finish'
    union all
    select x.at, x.by_id, r.id::text || x.what, 4,
           jsonb_build_object('kind', case when r.record_table = 'job_notes' then 'note' else 'file' end, 'what', x.what, 'purpose', a.purpose,
                              'reason', case when x.what = 'removed' and a.erased_at is null and n.erased_at is null then r.delete_reason end)
    from public.recycle_bin r
    left join public.attachments a on r.record_table = 'attachments' and a.tenant_id = r.tenant_id and a.id = r.record_id
    left join public.job_notes n on r.record_table = 'job_notes' and n.tenant_id = r.tenant_id and n.id = r.record_id
    cross join lateral (values ('removed', r.deleted_at, r.deleted_by), ('restored', r.restored_at, r.restored_by)) as x (what, at, by_id)
    where r.tenant_id = p_job.tenant_id and r.job_id = p_job.id and r.record_table in ('attachments', 'job_notes') and x.at is not null
      and coalesce(a.purpose, '') not in ('complaint_photo', 'invoice_photo') and coalesce(r.delete_reason, '') <> 'Upload did not finish'
    union all
    select n.created_at, n.created_by, n.id::text, 3, jsonb_build_object('kind', 'note', 'what', 'added')
    from public.job_notes n where n.tenant_id = p_job.tenant_id and n.job_id = p_job.id
    union all
    select x.at, x.by_id, a.id::text || x.what, 3,
           jsonb_build_object('kind', 'staff', 'what', x.what, 'name', nm.full_name, 'role', a.assignment_role)
    from public.job_assignments a
    left join names nm on nm.id = a.staff_id
    cross join lateral (values ('added', a.created_at, a.created_by), ('removed', a.removed_at, a.removed_by)) as x (what, at, by_id)
    where a.tenant_id = p_job.tenant_id and a.job_id = p_job.id and x.at is not null
    union all
    select m.created_at, m.created_by, m.id::text, 3,
           jsonb_build_object('kind', 'message', 'what', m.kind, 'name', m.template_name, 'channel', m.channel)
    from public.message_log m where m.tenant_id = p_job.tenant_id and m.job_id = p_job.id
    union all
    -- Money, only for those who see the order's payment panel.
    select r.created_at, r.created_by, r.id::text, 5,
           jsonb_build_object('kind', 'bill', 'what', r.row_kind, 'number', r.invoice_number, 'amount', r.amount::text, 'reason', r.reason)
    from public.invoice_rows r where v_money and r.tenant_id = p_job.tenant_id and r.bill_id = v_bill
    union all
    select l.created_at, l.created_by, l.id::text, 5,
           jsonb_build_object('kind', 'bill', 'what', 'number', 'old', l.old_values ->> 'invoice_number', 'new', l.new_values ->> 'invoice_number')
    from public.activity_log l
    where v_money and l.tenant_id = p_job.tenant_id and l.record_type = 'invoice_rows' and l.old_values is not null
      and l.new_values ? 'invoice_number'
      and l.record_id in (select r.id from public.invoice_rows r where r.tenant_id = p_job.tenant_id and r.bill_id = v_bill)
    union all
    select f.created_at, f.created_by, f.id::text, 5,
           jsonb_build_object('kind', 'bill', 'what', case when f.is_customer_paying then 'fee_on' else 'fee_off' end,
                              'amount', f.amount::text, 'reason', f.reason)
    from public.delivery_fees f where v_money and f.tenant_id = p_job.tenant_id and f.bill_id = v_bill
    union all
    select p.created_at, p.created_by, p.id::text, 6,
           jsonb_build_object('kind', 'bill', 'what', 'payment_' || p.kind, 'name', m.name, 'amount', p.amount::text, 'reason', p.reason)
    from public.payments p
    join public.payment_modes m on m.tenant_id = p.tenant_id and m.id = p.payment_mode_id
    where v_money and p.tenant_id = p_job.tenant_id and p.bill_id = v_bill and app.money_is_bill_payment(p)
    union all
    select sp.created_at, sp.created_by, sp.id::text, 7,
           jsonb_build_object('kind', 'bill', 'what', 'short', 'amount', sp.amount::text, 'reason', sp.reason)
    from public.short_payments sp where v_money and sp.tenant_id = p_job.tenant_id and sp.bill_id = v_bill
    union all
    select c.created_at, c.created_by, c.id::text, 5,
           jsonb_build_object('kind', 'bill', 'what', case when c.is_advance then 'pay_advance' else 'pay_on_delivery' end)
    from public.job_payment_choices c where v_money and c.tenant_id = p_job.tenant_id and c.job_id = p_job.id
  )
  select coalesce(jsonb_agg(l.line || jsonb_build_object('at', l.at, 'by', nm.full_name, 'is_system', l.by_id is null)
                            order by l.at, l.rank, l.seq), '[]')
  into v_out
  from lines l left join names nm on nm.id = l.by_id;
  return v_out;
end;
$$;

-- One read for the parts of the order page that need more than the order's own rows. Null when the
-- person may not see the order. The phone page leaves the history out.
create function public.job_extras(p_job_id uuid, p_history boolean default true) returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_job public.jobs;
begin
  if app.current_staff_id() is null then
    return null;
  end if;
  select * into v_job from public.jobs j where j.id = p_job_id and j.tenant_id = app.current_tenant_id();
  if v_job.id is null or not app.can_see_job(v_job.branch_id, v_job.id) then
    return null;
  end if;
  return jsonb_build_object(
    'flags', coalesce((select jsonb_agg(jsonb_build_object('flag_type_id', ft.id, 'name', ft.name, 'tone', ft.tone)
                                        order by ft.sort_order, ft.name)
                       from public.customer_flags cf
                       join public.flag_types ft on ft.tenant_id = cf.tenant_id and ft.id = cf.flag_type_id
                       where cf.tenant_id = v_job.tenant_id and cf.customer_id = v_job.customer_id and cf.removed_at is null
                         and ft.is_active), '[]'),
    'notes', coalesce((select jsonb_agg(jsonb_build_object('id', n.id, 'body', n.body, 'at', n.created_at, 'by', sd.full_name,
                                                           'can_remove', app.job_note_may_remove(v_job.branch_id, n.created_by, n.created_at))
                                        order by n.created_at desc, n.id desc)
                       from public.job_notes n
                       left join public.staff_directory() sd on sd.id = n.created_by
                       where n.tenant_id = v_job.tenant_id and n.job_id = v_job.id and n.deleted_at is null and n.erased_at is null), '[]'),
    'removable_files', coalesce((select jsonb_agg(a.id order by a.created_at) from public.attachments a
                                 where a.tenant_id = v_job.tenant_id and a.job_id = v_job.id and a.deleted_at is null and a.erased_at is null
                                   and a.purpose in ('job_photo', 'verification_photo', 'proof_of_delivery')
                                   and app.job_file_may_remove(v_job, a.created_by)), '[]'),
    'is_customer_paying_delivery', app.job_customer_pays_delivery(v_job),
    'history', case when p_history then app.job_history_rows(v_job) end);
end;
$$;

-- ---------------------------------------------------------------- what people do on it
create function app.add_job_note(p_job_id uuid, p_body text) returns uuid
language plpgsql security definer
set search_path = ''
as $$
declare
  v_caller record;
  v_job    public.jobs;
  v_body   text := btrim(coalesce(p_body, ''));
  v_id     uuid;
begin
  select * into v_caller from app.jobs_caller();
  v_job := app.jobs_load(p_job_id);
  if v_body = '' then
    perform app.jobs_fail('note_required', 'Write the note first.');
  end if;
  if char_length(v_body) > 1000 then
    perform app.jobs_fail('note_too_long', 'A note can have up to 1000 letters.');
  end if;
  insert into public.job_notes (tenant_id, branch_id, job_id, body, created_by)
  values (v_job.tenant_id, v_job.branch_id, v_job.id, v_body, v_caller.staff_id)
  returning id into v_id;
  return v_id;
end;
$$;

create function app.remove_job_note(p_note_id uuid, p_reason text) returns void
language plpgsql security definer
set search_path = ''
as $$
declare
  v_caller record;
  v_note   public.job_notes;
  v_job    public.jobs;
begin
  select * into v_caller from app.jobs_caller();
  -- The order first, then the note: the same order of locks as everything else.
  select * into v_note from public.job_notes n where n.id = p_note_id and n.tenant_id = v_caller.tenant_id;
  if v_note.id is null then
    perform app.jobs_fail('not_found', 'Note not found.', 'P0002');
  end if;
  v_job := app.jobs_load(v_note.job_id);
  select * into v_note from public.job_notes n where n.id = p_note_id for update;
  if v_note.erased_at is not null then
    perform app.jobs_fail('not_found', 'Note not found.', 'P0002');
  end if;
  if v_note.deleted_at is not null then
    perform app.jobs_fail('already_removed', 'This note is already removed.');
  end if;
  if not app.job_note_may_remove(v_job.branch_id, v_note.created_by, v_note.created_at) then
    perform app.jobs_fail('not_allowed', 'Only the person who wrote it (for a day), the branch manager or the Owner can remove this note.', '42501');
  end if;
  if nullif(btrim(p_reason), '') is null or char_length(btrim(p_reason)) > 300 then
    perform app.jobs_fail('reason_required', 'Say why the note is removed.');
  end if;
  update public.job_notes set deleted_at = now(), deleted_by = v_caller.staff_id, delete_reason = btrim(p_reason)
  where id = v_note.id;
end;
$$;

create function app.remove_job_file(p_attachment_id uuid, p_reason text) returns void
language plpgsql security definer
set search_path = ''
as $$
declare
  v_caller record;
  v_file   public.attachments;
  v_job    public.jobs;
  v_proof  text;
begin
  select * into v_caller from app.jobs_caller();
  -- The order first, then the file: the same order of locks as adding and completing.
  select * into v_file from public.attachments a
  where a.id = p_attachment_id and a.tenant_id = v_caller.tenant_id
    and a.purpose in ('job_photo', 'verification_photo', 'proof_of_delivery');
  if v_file.id is null then
    perform app.jobs_fail('not_found', 'File not found.', 'P0002');
  end if;
  v_job := app.jobs_load(v_file.job_id);
  select * into v_file from public.attachments a where a.id = p_attachment_id for update;
  if v_file.deleted_at is not null or v_file.erased_at is not null then
    perform app.jobs_fail('already_removed', 'This file is already removed.');
  end if;
  if not app.job_file_may_remove(v_job, v_file.created_by) then
    perform app.jobs_fail('not_allowed', 'You can no longer remove this file.', '42501');
  end if;
  if nullif(btrim(p_reason), '') is null or char_length(btrim(p_reason)) > 300 then
    perform app.jobs_fail('reason_required', 'Say why the file is removed.');
  end if;
  if exists (select 1 from public.job_custom_values v
             where v.tenant_id = v_job.tenant_id and v.value_attachment_id = v_file.id and v.deleted_at is null) then
    perform app.jobs_fail('photo_in_use', 'This photo is used in one of the order''s details. Change that detail first.');
  end if;
  -- What a finished step stands on stays until its replacement is there.
  select w.proof_of_delivery into v_proof from public.workspaces w where w.tenant_id = v_job.tenant_id and w.id = v_job.workspace_id;
  if ((v_file.purpose = 'proof_of_delivery' and v_job.completed_at is not null
       and (v_proof = 'photo' or (v_proof = 'photo_or_note' and v_job.proof_note is null)))
      or (v_file.purpose = 'verification_photo' and v_job.verification_decision = 'approved'))
     and not exists (select 1 from public.attachments a
                     where a.tenant_id = v_job.tenant_id and a.job_id = v_job.id and a.purpose = v_file.purpose and a.id <> v_file.id
                       and a.deleted_at is null and a.erased_at is null) then
    perform app.jobs_fail('photo_last_needed', 'This order needs this photo. Add the right one first, then remove this one.');
  end if;
  update public.attachments set deleted_at = now(), deleted_by = v_caller.staff_id, delete_reason = btrim(p_reason)
  where id = v_file.id;
end;
$$;

-- The server-only door for the order page's own actions (same design as jobs_action, DL-065).
create function public.order_action(p_session_id uuid, p_ip inet, p_action text, p_args jsonb) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v     jsonb := coalesce(p_args, '{}'::jsonb);
  v_out jsonb;
begin
  perform app.auth_act_as_session(p_session_id);
  perform app.auth_note_visitor_ip(p_ip);
  case p_action
    when 'add_note' then
      v_out := to_jsonb(app.add_job_note(nullif(v ->> 'job_id', '')::uuid, v ->> 'body'));
    when 'remove_note' then
      perform app.remove_job_note(nullif(v ->> 'note_id', '')::uuid, v ->> 'reason');
    when 'remove_file' then
      perform app.remove_job_file(nullif(v ->> 'attachment_id', '')::uuid, v ->> 'reason');
    else
      perform app.jobs_fail('value_invalid', 'Unknown order action.', '22023');
  end case;
  return jsonb_build_object('ok', true, 'data', v_out);
end;
$$;

revoke all on function app.is_job_erased(uuid, uuid), app.tg_job_value_changes_guard(), app.tg_jobs_value_changes(), app.tg_job_custom_values_changes(),
  app.tg_customers_anonymised_orders(), app.job_custom_value_text(public.job_custom_values), app.job_customer_pays_delivery(public.jobs),
  app.job_file_may_remove(public.jobs, uuid), app.job_note_may_remove(uuid, uuid, timestamptz), app.job_history_rows(public.jobs),
  app.add_job_note(uuid, text), app.remove_job_note(uuid, text), app.remove_job_file(uuid, text) from public, anon, authenticated;
revoke all on function public.job_extras(uuid, boolean) from public, anon;
grant execute on function public.job_extras(uuid, boolean) to authenticated;
revoke all on function public.order_action(uuid, inet, text, jsonb) from public, anon, authenticated;
grant execute on function public.order_action(uuid, inet, text, jsonb) to service_role;

-- ---------------------------------------------------------------- additions to functions already there
-- Each starts from the text that is live when this runs, and stops if the place is not found.
create function pg_temp.add_to_function(p_function regprocedure, p_find text, p_put text) returns void
language plpgsql as $$
declare
  v_def text := pg_get_functiondef(p_function);
begin
  if array_length(string_to_array(v_def, p_find), 1) is distinct from 2 then
    raise exception 'The place to add to was not found once in %', p_function;
  end if;
  execute replace(v_def, p_find, p_put);
end;
$$;

-- One-time keys work for the new door.
select pg_temp.add_to_function('public.keyed_action(text, uuid, inet, text, jsonb, text)',
  $f$'owner_handover_action'$f$, $f$'owner_handover_action', 'order_action'$f$);

-- "Other" needs words (the table refuses it already; now the person is told why).
select pg_temp.add_to_function('app.jobs_create_entry(jsonb, uuid)',
  $f$    if (p_entry ->> 'call_back_on')::date < v_today then$f$,
  $f$    if p_entry ->> 'defer_reason' = 'other' and nullif(btrim(p_entry ->> 'defer_reason_text'), '') is null then
      perform app.jobs_fail('defer_words_required', 'Write the reason in a few words.');
    end if;
    if (p_entry ->> 'call_back_on')::date < v_today then$f$);

-- An outside driver has no tracking link (section 8.3), so the dispatch message could not be sent at
-- all. Now it goes without that sentence, names the driver, and carries the extra charge line.
select pg_temp.add_to_function('app.msg_open_template(uuid, uuid)',
  $f$  if position('{tracking link}' in v_tpl.message_text) > 0 then$f$,
  $f$  if v_job.external_driver_id is not null and position('{tracking link}' in v_tpl.message_text) > 0 then
    -- A sentence of its own goes whole; inside a sentence only the clause between its commas goes.
    v_tpl.message_text := regexp_replace(v_tpl.message_text, '(^|[.!?\n])[^.,;!?\n]*\{tracking link\}[^.,;!?\n]*[.,;!?]?', '\1', 'g');
    v_tpl.message_text := btrim(regexp_replace(v_tpl.message_text, '[,;][^.,;!?\n]*\{tracking link\}[^.,;!?\n]*', '', 'g'), E' \n');
    if v_tpl.message_text = '' then
      perform app.jobs_fail('external_driver', 'Orders with an external driver have no tracking link.');
    end if;
  end if;
  if position('{tracking link}' in v_tpl.message_text) > 0 then$f$);
select pg_temp.add_to_function('app.msg_open_template(uuid, uuid)',
  $f$app.msg_values(v_job));$f$,
  $f$app.msg_values(v_job)
    || case when v_job.external_driver_id is null then '{}'::jsonb
            else (select jsonb_build_object('staff name', d.name) from public.external_drivers d
                  where d.tenant_id = v_job.tenant_id and d.id = v_job.external_driver_id) end);$f$);
select pg_temp.add_to_function('app.msg_open_template(uuid, uuid)',
  $f$'template_name', v_tpl.name);$f$,
  $f$'template_name', v_tpl.name,
                                      'extra_charge_notice', v_tpl.when_used = 'dispatched_tracking' and v_job.external_driver_id is not null
                                                             and not app.job_customer_pays_delivery(v_job));$f$);
drop function pg_temp.add_to_function(regprocedure, text, text);

select app.p4_attach_write_guards();
select app.p4_mirror_support_reads();
