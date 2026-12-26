-- Photos of the bill (M3, DL-5730 to DL-5735; docs/bills-and-day-close.md; card TC-P22M3-05).
--
-- 1. Up to five photos or PDF files of the bill on an order, added by whoever may enter the bill. They are
--    money: only people who may see the order's money see them. They stay after the order is completed.
-- 2. A company switch for the automatic check of the photo against the typed bill. It is off for every
--    company and on no settings page until the check has passed on real phones (DL-5740).
-- 3. The answer of that check comes from the browser, so it is only a hint: it never changes a bill and never
--    stops an order. "Differs" puts the order on "Bills to check" until someone in the office has looked.

alter table public.attachments drop constraint attachments_purpose_check;
alter table public.attachments
  add constraint attachments_purpose_check
  check (purpose in ('customer_photo', 'job_photo', 'verification_photo', 'proof_of_delivery', 'order_upload',
                     'checklist_photo', 'complaint_photo', 'invoice_photo'));

alter table public.tenant_settings add column is_bill_photo_check_on boolean not null default false;
comment on column public.tenant_settings.is_bill_photo_check_on is
  'DL-5735: read each bill photo and compare it with the typed bill. Off for every company until the trial on real phones has passed.';

create table public.bill_photo_checks (
  id             uuid primary key default gen_random_uuid(),
  tenant_id      uuid not null references public.tenants (id) on delete restrict,
  branch_id      uuid not null,
  job_id         uuid not null,
  attachment_id  uuid not null,
  answer         text not null check (answer in ('matches', 'differs', 'unread', 'looked_at')),
  bill_amount    numeric(14, 2) not null,
  read_amount    numeric(14, 2) check (read_amount >= 0),
  is_number_seen boolean,
  created_at     timestamptz not null default now(),
  created_by     uuid not null,
  unique (tenant_id, id),
  foreign key (tenant_id, branch_id) references public.branches (tenant_id, id) on delete restrict,
  foreign key (tenant_id, job_id) references public.jobs (tenant_id, id) on delete restrict,
  foreign key (tenant_id, attachment_id) references public.attachments (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict
);
create index bill_photo_checks_attachment_idx on public.bill_photo_checks (tenant_id, attachment_id, created_at desc);
create index bill_photo_checks_branch_idx on public.bill_photo_checks (tenant_id, branch_id) where answer = 'differs';
create index bill_photo_checks_job_idx on public.bill_photo_checks (tenant_id, job_id);
create index bill_photo_checks_created_by_idx on public.bill_photo_checks (tenant_id, created_by);

comment on table public.bill_photo_checks is
  'DL-5734: what the browser read on a bill photo, against the bill at that moment, and when someone looked. A hint, never proof. Never changed.';

alter table public.bill_photo_checks enable row level security;
revoke all on public.bill_photo_checks from public, anon, authenticated, service_role;
grant select on public.bill_photo_checks to authenticated, service_role;
create policy bill_photo_checks_select on public.bill_photo_checks for select to authenticated
  using ((tenant_id = (select app.current_tenant_id())
          and (branch_id = any ((select app.money_branch_ids())::uuid[])
               or job_id in (select unnest((select app.my_job_ids_for('money'))))))
         or (select app.is_super_admin()));

create trigger bill_photo_checks_refuse_change before update or delete on public.bill_photo_checks
  for each row execute function app.tg_refuse_change();
create trigger bill_photo_checks_refuse_truncate before truncate on public.bill_photo_checks
  for each statement execute function app.tg_refuse_change();
create trigger bill_photo_checks_row_defaults before insert on public.bill_photo_checks
  for each row execute function app.tg_row_defaults('no_updated_at');
create trigger bill_photo_checks_activity after insert on public.bill_photo_checks
  for each row execute function app.tg_activity_log('money.bill_photo_check');
create trigger a0_p4_write_guard before insert or delete or update on public.bill_photo_checks
  for each row execute function app.tg_p4_write_guard();

-- ---------------------------------------------------------------------------
-- Who may read the records and open the files
-- ---------------------------------------------------------------------------

create or replace function app.tg_attachments_order_upload_guard()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
begin
  if app.is_untrusted() and (old.purpose in ('order_upload', 'complaint_photo', 'invoice_photo')
                             or new.purpose in ('order_upload', 'complaint_photo', 'invoice_photo')) then
    raise exception 'This file is removed from its own screen.' using errcode = '42501';
  end if;
  return new;
end;
$function$;

create or replace function app.can_use_attachment_path(p_name text)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_parts     text[] := string_to_array(p_name, '/');
  v_customer  uuid;
  v_job       uuid;
  v_complaint uuid;
  v_branch    uuid;
  v_me        uuid;
begin
  if cardinality(v_parts) not in (4, 6) or p_name like '%..%' then
    return false;
  end if;
  if v_parts[1] is distinct from app.current_tenant_id()::text or v_parts[2] <> 'customers' then
    return false;
  end if;
  begin
    v_customer := v_parts[3]::uuid;
    if cardinality(v_parts) = 6 then
      if v_parts[4] = 'jobs' then
        v_job := v_parts[5]::uuid;
      elsif v_parts[4] = 'complaints' then
        v_complaint := v_parts[5]::uuid;
      else
        return false;
      end if;
    end if;
  exception when others then
    return false;
  end;
  if v_job is null and v_complaint is null then
    return app.customer_status(app.current_tenant_id(), v_customer) is not null
       and app.can_view_customer(v_customer);
  end if;
  if v_complaint is not null then
    v_me := app.current_staff_id();
    select c.branch_id into v_branch from public.complaints c
    where c.tenant_id = app.current_tenant_id() and c.id = v_complaint
      and ((c.assigned_staff_id = v_me and not c.branch_id = any (app.own_work_off_branch_ids('jobs', 'jobs.manage_complaints'))) or c.created_by = v_me
           or c.branch_id = any ((app.branch_ids_with('jobs.manage_complaints'))::uuid[]));
    return v_branch is not null
       and exists (select 1 from public.attachments a
                   where a.tenant_id = app.current_tenant_id() and a.complaint_id = v_complaint
                     and a.purpose = 'complaint_photo' and a.storage_path = p_name);
  end if;
  select j.branch_id into v_branch from public.jobs j
  where j.tenant_id = app.current_tenant_id() and j.id = v_job;
  return v_branch is not null
     and app.can_see_job(v_branch, v_job)
     and exists (select 1 from public.attachments a
                 where a.tenant_id = app.current_tenant_id() and a.job_id = v_job and a.storage_path = p_name
                   -- A photo of the bill is money: only for those who may see the order's money (DL-5731).
                   and (a.purpose <> 'invoice_photo' or app.can_see_job_part(v_branch, v_job, 'money')));
end;
$function$;

create or replace function public.job_sheet(p_job_id uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  select jsonb_build_object(
    'job', to_jsonb(j) - 'tenant_id',
    'workspace', (select jsonb_build_object('id', w.id, 'name', w.display_name, 'type', w.workspace_type,
                                            'proof_of_delivery', w.proof_of_delivery, 'is_team_allowed', w.is_team_allowed,
                                            'is_lead_worker_used', w.is_lead_worker_used)
                  from public.workspaces w where w.tenant_id = j.tenant_id and w.id = j.workspace_id),
    'branch_name', (select b.name from public.branches b where b.tenant_id = j.tenant_id and b.id = j.branch_id),
    'customer', (select jsonb_build_object('id', c.id, 'name', c.name, 'mobile', c.mobile, 'status', c.status)
                 from public.customers c where c.tenant_id = j.tenant_id and c.id = j.customer_id),
    'person', (select jsonb_build_object('id', p.id, 'name', p.name, 'relation', p.relation)
               from public.customer_people p where p.tenant_id = j.tenant_id and p.id = j.person_id),
    'people', coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'name', p.name, 'relation', p.relation)
                                         order by p.created_at)
                        from public.customer_people p where p.tenant_id = j.tenant_id and p.customer_id = j.customer_id
                          and p.is_active and p.erased_at is null), '[]'::jsonb),
    'cancel_category', (select c.name from public.job_cancel_categories c
                        where c.tenant_id = j.tenant_id and c.id = j.cancel_category_id),
    'external_driver', (select jsonb_build_object('name', d.name) from public.external_drivers d
                        where d.tenant_id = j.tenant_id and d.id = j.external_driver_id),
    'address', (select jsonb_build_object('id', a.id, 'address_text', a.address_text, 'landmark', a.landmark,
                                          'pin_code', a.pin_code, 'map_link', a.map_link,
                                          'latitude', a.latitude, 'longitude', a.longitude)
                from public.customer_addresses a where a.tenant_id = j.tenant_id and a.id = j.address_id and a.erased_at is null),
    'stages', (select jsonb_agg(jsonb_build_object('id', s.id, 'name', s.name, 'tag', s.tag, 'colour', s.colour,
                                                   'sort_order', s.sort_order, 'is_hidden', s.is_hidden) order by s.sort_order)
               from public.workspace_stages s where s.tenant_id = j.tenant_id and s.workspace_id = j.workspace_id),
    'history', coalesce((select jsonb_agg(jsonb_build_object('event', h.event, 'from_stage_id', h.from_stage_id,
                                                              'to_stage_id', h.to_stage_id, 'reason', h.reason,
                                                              'reason_text', h.reason_text, 'at', h.created_at,
                                                              'by', (select sd.full_name from public.staff_directory() sd where sd.id = h.created_by))
                                           order by h.created_at, h.id)
                         from public.job_stage_history h where h.tenant_id = j.tenant_id and h.job_id = j.id), '[]'::jsonb),
    'team', coalesce((select jsonb_agg(jsonb_build_object('staff_id', a.staff_id, 'role', a.assignment_role,
                                                          'is_lead_worker', a.is_lead_worker,
                                                          'name', (select sd.full_name from public.staff_directory() sd where sd.id = a.staff_id))
                                       order by a.assignment_role, a.created_at)
                      from public.job_assignments a where a.tenant_id = j.tenant_id and a.job_id = j.id and a.removed_at is null), '[]'::jsonb),
    'fields', coalesce((select jsonb_agg(jsonb_build_object('id', f.id, 'label', f.label, 'type', f.field_type, 'options', f.options,
                                                            'required_before_stage_id', f.required_before_stage_id,
                                                            'value', (select coalesce(to_jsonb(v.value_text), to_jsonb(v.value_number),
                                                                                      to_jsonb(v.value_date), to_jsonb(v.value_bool),
                                                                                      to_jsonb(v.value_attachment_id))
                                                                      from public.job_custom_values v
                                                                      where v.tenant_id = j.tenant_id and v.job_id = j.id
                                                                        and v.field_id = f.id and v.deleted_at is null))
                                         order by f.sort_order, f.label)
                        from public.workspace_custom_fields f
                        where f.tenant_id = j.tenant_id and f.workspace_id = j.workspace_id and f.is_active
                          and ((select app.has_permission('jobs.view_queue')) or f.is_visible_to_field)), '[]'::jsonb),
    'files', coalesce((select jsonb_agg(jsonb_build_object('id', a.id, 'purpose', a.purpose, 'file_name', a.file_name,
                                                           'storage_path', a.storage_path, 'at', a.created_at) order by a.created_at)
                       from public.attachments a where a.tenant_id = j.tenant_id and a.job_id = j.id
                         and a.purpose <> 'invoice_photo'
                         and a.deleted_at is null and a.erased_at is null), '[]'::jsonb),
    'trip_jobs', coalesce((select jsonb_agg(jsonb_build_object('id', t.id, 'job_number', t.job_number) order by t.job_number)
                           from public.jobs t where t.tenant_id = j.tenant_id and t.trip_id = j.trip_id and t.id <> j.id), '[]'::jsonb),
    'completion_blockers', to_jsonb(app.job_completion_blockers(j.id)),
    'can_edit', app.jobs_can_edit(j)
  )
  from public.jobs j
  where j.tenant_id = (select app.current_tenant_id()) and j.id = p_job_id
$function$;

create or replace function app.tg_recycle_bin_register()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_row      jsonb := to_jsonb(new);
  v_customer uuid := (v_row ->> 'customer_id')::uuid;
  v_job      uuid := (v_row ->> 'job_id')::uuid;
begin
  if v_row ->> 'purpose' = 'invoice_photo' then
    return null;
  end if;
  if tg_table_name = 'job_custom_values' then
    select j.customer_id into v_customer from public.jobs j where j.tenant_id = new.tenant_id and j.id = v_job;
  end if;
  if old.deleted_at is null and new.deleted_at is not null then
    insert into public.recycle_bin (tenant_id, record_table, record_id, customer_id, job_id, deleted_at, deleted_by, delete_reason)
    values (new.tenant_id, tg_table_name, new.id, v_customer, v_job, new.deleted_at,
            (v_row ->> 'deleted_by')::uuid, nullif(btrim(v_row ->> 'delete_reason'), ''))
    on conflict do nothing;
  elsif old.deleted_at is not null and new.deleted_at is null then
    update public.recycle_bin rb
    set restored_at = now(), restored_by = coalesce(app.current_staff_id(), rb.deleted_by, rb.created_by)
    where rb.tenant_id = new.tenant_id and rb.record_table = tg_table_name and rb.record_id = new.id
      and rb.restored_at is null;
  end if;
  return null;
end;
$function$;

-- The record of a bill photo (its file name, who added it) is money too: on top of the rule every file has,
-- it needs the money of the order's branch, or the order to be the person's own.
alter policy attachments_select on public.attachments
  using ((((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND (( SELECT app.permission_scope('customers.view'::text)) = 'full'::text OR (( SELECT app.permission_scope('customers.view'::text)) = 'own'::text AND customer_id = ANY (( SELECT app.own_customer_ids())::uuid[]))) AND ((purpose <> 'complaint_photo'::text) OR (complaint_id IN ( SELECT c.id
   FROM complaints c)))
   AND ((purpose <> 'invoice_photo'::text) OR (job_id IN ( SELECT j.id FROM public.jobs j
     WHERE j.branch_id = ANY (( SELECT app.money_branch_ids())::uuid[]) OR j.id = ANY (( SELECT app.my_job_ids_for('money'::text))::uuid[]))))) OR ( SELECT app.is_super_admin() AS is_super_admin)));

-- ---------------------------------------------------------------------------
-- Add, remove, and the answer of the check
-- ---------------------------------------------------------------------------

-- Whoever may enter the bill, while the order runs; the office also afterwards. Not on a cancelled order.
create or replace function app.bill_photo_may_change(p_job public.jobs) returns boolean
language sql stable
set search_path = ''
as $$
  select p_job.cancelled_at is null
     and case when p_job.completed_at is null then app.money_may_bill(p_job) else app.money_is_office(p_job) end
$$;

create or replace function app.bill_photo_job(p_job_id uuid) returns public.jobs
language plpgsql
set search_path = ''
as $$
declare
  v_job public.jobs;
begin
  v_job := app.money_load_job(p_job_id);
  if not app.money_may_record(v_job) then
    perform app.jobs_fail('not_allowed', 'You cannot record money on this job.', '42501');
  end if;
  if v_job.cancelled_at is not null then
    perform app.jobs_fail('job_ended', 'This job is cancelled.');
  end if;
  if not app.bill_photo_may_change(v_job) then
    perform app.jobs_fail(case when v_job.completed_at is null or app.money_is_product(v_job) then 'office_bills' else 'job_ended' end,
                          'The office looks after the photos of this bill.', '42501');
  end if;
  return v_job;
end;
$$;

-- Records a file about to be sent to the order's own folder (record first, then upload, DL-065).
create or replace function app.bill_photo_add(p jsonb) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_job  public.jobs := app.bill_photo_job(nullif(p ->> 'job_id', '')::uuid);
  v_mime text := p ->> 'mime_type';
  v_size integer := (p ->> 'size_bytes')::integer;
  v_path text := p ->> 'storage_path';
  v_id   uuid;
begin
  if v_mime is null or v_mime not in ('image/jpeg', 'image/png', 'image/webp', 'image/heic', 'application/pdf') then
    perform app.jobs_fail('file_type_invalid', 'This type of file is not accepted here.');
  end if;
  if v_size is null or v_size < 1 or v_size > 5242880 then
    perform app.jobs_fail('file_too_big', 'A file can be up to 5 MB.');
  end if;
  if v_path is null
     or v_path !~ ('^' || v_job.tenant_id::text || '/customers/' || v_job.customer_id::text || '/jobs/' || v_job.id::text
                   || '/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.(jpg|png|webp|heic|pdf)$') then
    perform app.jobs_fail('path_invalid', 'The file is not in this order''s folder.', '42501');
  end if;
  -- The same file sent twice is one file.
  select a.id into v_id from public.attachments a
  where a.tenant_id = v_job.tenant_id and a.storage_path = v_path and a.created_by = app.current_staff_id();
  if v_id is not null then
    return jsonb_build_object('id', v_id, 'repeated', true);
  end if;
  if (select count(*) from public.attachments a
      where a.tenant_id = v_job.tenant_id and a.job_id = v_job.id and a.purpose = 'invoice_photo'
        and a.deleted_at is null and a.erased_at is null) >= 5 then
    perform app.jobs_fail('photo_limit', 'This bill already has the most photos allowed.');
  end if;
  insert into public.attachments (tenant_id, customer_id, job_id, purpose, storage_path, file_name, mime_type, size_bytes, created_by)
  values (v_job.tenant_id, v_job.customer_id, v_job.id, 'invoice_photo', v_path,
          left(coalesce(nullif(btrim(p ->> 'file_name'), ''), 'bill'), 200), v_mime, v_size, app.current_staff_id())
  returning id into v_id;
  return jsonb_build_object('id', v_id);
end;
$$;

create or replace function app.bill_photo_load(p_attachment_id uuid) returns public.attachments
language plpgsql security definer
set search_path = ''
as $$
declare
  v_file public.attachments;
begin
  select * into v_file from public.attachments a
  where a.id = p_attachment_id and a.tenant_id = app.current_tenant_id() and a.purpose = 'invoice_photo'
    and a.deleted_at is null and a.erased_at is null
  for update;
  if v_file.id is null then
    perform app.jobs_fail('not_found', 'Photo not found.', 'P0002');
  end if;
  return v_file;
end;
$$;

create or replace function app.bill_photo_remove(p jsonb) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_file   public.attachments := app.bill_photo_load(nullif(p ->> 'attachment_id', '')::uuid);
  v_reason text := app.money_text(p ->> 'reason', 300);
  v_job    public.jobs := app.bill_photo_job(v_file.job_id);
begin
  if not app.money_is_office(v_job) and v_file.created_by is distinct from app.current_staff_id() then
    perform app.jobs_fail('not_your_bill', 'Someone else added this photo. Ask them or the office.', '42501');
  end if;
  if v_reason is null then
    perform app.jobs_fail('reason_required', 'Say why the photo is removed.');
  end if;
  update public.attachments set deleted_at = now(), deleted_by = app.current_staff_id(), delete_reason = v_reason where id = v_file.id;
  return jsonb_build_object('id', v_file.id);
end;
$$;

create or replace function app.bill_photo_check(p jsonb) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_file   public.attachments := app.bill_photo_load(nullif(p ->> 'attachment_id', '')::uuid);
  v_job    public.jobs := app.bill_photo_job(v_file.job_id);
  v_answer text := p ->> 'answer';
  v_id     uuid;
begin
  if not coalesce((select ts.is_bill_photo_check_on from public.tenant_settings ts where ts.tenant_id = v_job.tenant_id), false) then
    perform app.jobs_fail('check_off', 'The photo check is switched off.');
  end if;
  if v_answer is null or v_answer not in ('matches', 'differs', 'unread') then
    perform app.jobs_fail('value_invalid', 'Not valid.', '22023');
  end if;
  insert into public.bill_photo_checks (tenant_id, branch_id, job_id, attachment_id, answer, bill_amount, read_amount, is_number_seen, created_at, created_by)
  values (v_job.tenant_id, v_job.branch_id, v_job.id, v_file.id, v_answer, app.money_job_invoice_amount(v_job.tenant_id, v_job.id),
          case when v_answer <> 'unread' then (p ->> 'read_amount')::numeric end, (p ->> 'number_seen')::boolean, clock_timestamp(), app.current_staff_id())
  returning id into v_id;
  return jsonb_build_object('id', v_id);
end;
$$;

create or replace function app.bill_photo_looked_at(p jsonb) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_file public.attachments := app.bill_photo_load(nullif(p ->> 'attachment_id', '')::uuid);
  v_job  public.jobs := app.money_load_job(v_file.job_id);
  v_id   uuid;
begin
  if not app.money_is_office(v_job) then
    perform app.jobs_fail('not_allowed', 'Only the office can do this.', '42501');
  end if;
  insert into public.bill_photo_checks (tenant_id, branch_id, job_id, attachment_id, answer, bill_amount, created_at, created_by)
  values (v_job.tenant_id, v_job.branch_id, v_job.id, v_file.id, 'looked_at', app.money_job_invoice_amount(v_job.tenant_id, v_job.id),
          clock_timestamp(), app.current_staff_id())
  returning id into v_id;
  return jsonb_build_object('id', v_id);
end;
$$;

revoke execute on function app.bill_photo_may_change(public.jobs), app.bill_photo_job(uuid), app.bill_photo_add(jsonb), app.bill_photo_load(uuid),
  app.bill_photo_remove(jsonb), app.bill_photo_check(jsonb), app.bill_photo_looked_at(jsonb) from public, anon, authenticated;
grant execute on function app.bill_photo_may_change(public.jobs), app.bill_photo_job(uuid), app.bill_photo_add(jsonb), app.bill_photo_load(uuid),
  app.bill_photo_remove(jsonb), app.bill_photo_check(jsonb), app.bill_photo_looked_at(jsonb) to service_role;

create or replace function public.money_action(p_session_id uuid, p_ip inet, p_action text, p_args jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v      jsonb := coalesce(p_args, '{}'::jsonb);
  v_out  jsonb;
begin
  perform app.auth_act_as_session(p_session_id);
  perform app.auth_note_visitor_ip(p_ip);
  case p_action
    when 'add_invoice_row' then v_out := app.money_add_invoice_row(v);
    when 'correct_invoice_row' then v_out := app.money_correct_invoice_row(v);
    when 'set_invoice_number' then v_out := app.money_set_invoice_number(v);
    when 'mark_no_invoice' then v_out := app.money_mark_no_invoice(v);
    when 'set_delivery_fee' then v_out := app.money_set_delivery_fee(v);
    when 'record_payment' then v_out := app.money_record_payment(v);
    when 'correct_payment' then v_out := app.money_correct_payment(v);
    when 'start_handover' then v_out := app.money_start_handover(v);
    when 'confirm_handover' then v_out := app.money_confirm_handover(v);
    when 'cancel_handover' then v_out := app.money_cancel_handover(v);
    when 'record_driver_handover' then v_out := app.money_record_driver_handover(v);
    when 'reverse_handover' then v_out := app.money_reverse_handover(v);
    when 'close_day' then v_out := app.money_close_day(v);
    when 'override_driver_limit' then v_out := app.money_override_driver_limit(v);
    when 'set_payment_choice' then v_out := app.money_set_payment_choice(v);
    when 'complete_and_collect' then v_out := app.money_complete_and_collect(v);
    when 'add_bill_photo' then v_out := app.bill_photo_add(v);
    when 'remove_bill_photo' then v_out := app.bill_photo_remove(v);
    when 'check_bill_photo' then v_out := app.bill_photo_check(v);
    when 'bill_photo_looked_at' then v_out := app.bill_photo_looked_at(v);
    when 'set_day_close_alert' then v_out := app.money_set_day_close_alert(v);
    else
      perform app.jobs_fail('value_invalid', 'Unknown money action.', '22023');
  end case;
  return jsonb_build_object('ok', true, 'data', v_out);
exception
  -- A malformed id or number from the screen is a refusal, not a server error.
  when invalid_text_representation or numeric_value_out_of_range or invalid_datetime_format then
    raise exception 'A value is not valid.' using errcode = '22023', hint = 'value_invalid';
end;
$function$;

-- ---------------------------------------------------------------------------
-- Reads
-- ---------------------------------------------------------------------------

-- The photos of an order's bill (no links: the server signs them for ten minutes). Null for anyone who may
-- not see the order's money.
create or replace function public.money_bill_photos(p_job_id uuid) returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_job    public.jobs;
  v_photos jsonb;
  v_may    boolean;
  v_office boolean;
  v_check  boolean;
begin
  select * into v_job from public.jobs j where j.id = p_job_id and j.tenant_id = app.current_tenant_id();
  if v_job.id is null or not app.can_see_job(v_job.branch_id, v_job.id)
     or not app.can_see_job_part(v_job.branch_id, v_job.id, 'money') then
    return null;
  end if;
  v_office := app.money_is_office(v_job);
  v_check := coalesce((select ts.is_bill_photo_check_on from public.tenant_settings ts where ts.tenant_id = v_job.tenant_id), false);
  v_may := app.money_may_record(v_job) and app.bill_photo_may_change(v_job);
  select coalesce(jsonb_agg(jsonb_build_object(
           'id', a.id, 'file_name', a.file_name, 'mime_type', a.mime_type, 'storage_path', a.storage_path, 'at', a.created_at,
           'by', s.full_name, 'is_stored', app.order_upload_is_stored(a.storage_path, a.size_bytes),
           'can_remove', v_may and (v_office or a.created_by is not distinct from app.current_staff_id()),
           'check', (select jsonb_build_object('answer', c.answer, 'read_amount', c.read_amount, 'bill_amount', c.bill_amount)
                     from public.bill_photo_checks c where v_check and c.tenant_id = a.tenant_id and c.attachment_id = a.id
                     order by c.created_at desc, c.id desc limit 1)) order by a.created_at, a.id), '[]')
    into v_photos
  from public.attachments a
  left join public.staff_profiles s on s.tenant_id = a.tenant_id and s.id = a.created_by
  where a.tenant_id = v_job.tenant_id and a.job_id = v_job.id and a.purpose = 'invoice_photo'
    and a.deleted_at is null and a.erased_at is null;
  return jsonb_build_object(
    'photos', v_photos, 'max_photos', 5, 'can_change', v_may, 'can_add', v_may and jsonb_array_length(v_photos) < 5,
    'is_check_on', v_check);
end;
$$;

-- "Bills to check": photos whose latest answer is that they differ from the bill. Null without the branch's money.
create or replace function public.money_bills_to_check(p_branch_id uuid) returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
begin
  if v_tenant is null or p_branch_id is null or not coalesce(p_branch_id = any (app.money_balance_branch_ids()), false) then
    return null;
  end if;
  if not coalesce((select ts.is_bill_photo_check_on from public.tenant_settings ts where ts.tenant_id = v_tenant), false) then
    return '[]';
  end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object('attachment_id', d.attachment_id, 'job_id', j.id, 'job_number', j.job_number,
                                        'bill_amount', d.bill_amount, 'read_amount', d.read_amount, 'at', d.created_at)
                     order by d.created_at)
    from public.bill_photo_checks d
    join public.jobs j on j.tenant_id = d.tenant_id and j.id = d.job_id
    join public.attachments a on a.tenant_id = d.tenant_id and a.id = d.attachment_id and a.deleted_at is null and a.erased_at is null
    where d.tenant_id = v_tenant and d.branch_id = p_branch_id and d.answer = 'differs'
      and not exists (select 1 from public.bill_photo_checks l
                      where l.tenant_id = d.tenant_id and l.attachment_id = d.attachment_id
                        and (l.created_at, l.id) > (d.created_at, d.id))), '[]');
end;
$$;

revoke all on function public.money_bill_photos(uuid), public.money_bills_to_check(uuid) from public, anon;
grant execute on function public.money_bill_photos(uuid), public.money_bills_to_check(uuid) to authenticated, service_role;

select app.p4_mirror_support_reads();
