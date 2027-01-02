-- "Remove personal details" reaches every place that holds the person's name, number or words about them (DL-6046,
-- card TC-P22M13-14). Nothing is deleted: the record stays, the words go. No customer was removed yet when this was
-- written, so no row changes here.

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

-- A record whose number was taken away says so; without that a number is still required.
alter table public.leads add column erased_at timestamptz;
alter table public.booking_requests add column erased_at timestamptz;
alter table public.sms_log add column erased_at timestamptz;
alter table public.sms_otps add column erased_at timestamptz;
alter table public.leads alter column mobile drop not null, add constraint leads_mobile_or_erased check (mobile is not null or erased_at is not null);
alter table public.booking_requests alter column mobile drop not null, add constraint booking_requests_mobile_or_erased check (mobile is not null or erased_at is not null);
alter table public.sms_log alter column to_mobile drop not null, add constraint sms_log_mobile_or_erased check (to_mobile is not null or erased_at is not null);
alter table public.sms_otps alter column mobile drop not null, add constraint sms_otps_mobile_or_erased check (mobile is not null or erased_at is not null);

-- ---------------------------------------------------------------- records that never change, except for this
-- True only while app.erase_customer_words runs, and never for a person's own statement.
create function app.is_erasing() returns boolean
language sql stable set search_path to ''
as $$ select coalesce(current_setting('app.erasing', true), '') = 'on' and not app.is_untrusted() $$;

-- Did this change only take words away: every other column is as it was, and these are empty or say 'Removed'?
create function app.is_only_erased(p_old jsonb, p_new jsonb, p_words text[]) returns boolean
language sql stable set search_path to ''
as $$
  select app.is_erasing()
     and p_new - p_words - 'updated_at' - 'erased_at' = p_old - p_words - 'updated_at' - 'erased_at'
     and not exists (select 1 from unnest(p_words) w
                     where p_new -> w is distinct from p_old -> w and coalesce(p_new -> w, 'null') not in ('null', '"Removed"', '{}'))
$$;

-- "Never changed or deleted", for a record with words in the columns named: they can be taken away, nothing else.
create function app.tg_refuse_change_but_erase() returns trigger
language plpgsql set search_path to ''
as $$
declare
  -- What the database works out itself is not worked out yet before the change.
  v_own text[] := array(select a.attname::text from pg_catalog.pg_attribute a where a.attrelid = tg_relid and a.attgenerated <> '');
begin
  if tg_op = 'UPDATE' and app.is_only_erased(to_jsonb(old) - v_own, to_jsonb(new) - v_own, tg_argv) then
    return new;
  end if;
  raise exception 'Rows in % can never be changed or deleted.', tg_table_name using errcode = '42501';
end;
$$;

create or replace trigger lead_calls_refuse_change before update or delete on public.lead_calls
  for each row execute function app.tg_refuse_change_but_erase('reason', 'note');
create or replace trigger complaint_updates_refuse_change before update or delete on public.complaint_updates
  for each row execute function app.tg_refuse_change_but_erase('note');
create or replace trigger ratings_refuse_update before update or delete on public.ratings
  for each row execute function app.tg_refuse_change_but_erase('comment');
create or replace trigger job_stage_history_refuse_update before update or delete on public.job_stage_history
  for each row execute function app.tg_refuse_change_but_erase('reason_text');
create or replace trigger recurring_plan_calls_refuse_change before update or delete on public.recurring_plan_calls
  for each row execute function app.tg_refuse_change_but_erase('reason_text');
create or replace trigger recurring_plan_changes_refuse_change before update or delete on public.recurring_plan_changes
  for each row execute function app.tg_refuse_change_but_erase('reason');
create or replace trigger offline_changes_refuse_update before update or delete on public.offline_changes
  for each row execute function app.tg_refuse_change_but_erase('payload');

select pg_temp.swap(p_function => 'app.tg_p3_frozen()',
  p_from => $x$  foreach v_col in array tg_argv loop$x$,
  p_to => $x$  if tg_table_name in ('booking_requests', 'offline_conflicts', 'jobs') and app.is_erasing()
     and app.is_only_erased(to_jsonb(old), to_jsonb(new), case tg_table_name when 'booking_requests' then array['mobile', 'pin_code', 'ip_address']
           when 'jobs' then array['needs_text', 'requested_window', 'defer_reason_text', 'defer_offer', 'verification_note', 'proof_note', 'cancel_reason_text', 'redo_reason']
           else array['overwritten_value', 'winning_value'] end) then
    return new;
  end if;
  foreach v_col in array tg_argv loop$x$);
select pg_temp.swap(p_function => 'app.tg_sms_log_guard()',
  p_from => $x$
begin
$x$, p_to => $x$
begin
  if app.is_only_erased(to_jsonb(old), to_jsonb(new), array['to_mobile', 'body_shown']) then
    return new;
  end if;
$x$);
select pg_temp.swap(p_function => 'app.tg_sms_otps_guard()',
  p_from => $x$
begin
$x$, p_to => $x$
begin
  if app.is_only_erased(to_jsonb(old), to_jsonb(new), array['mobile']) then
    return new;
  end if;
$x$);
select pg_temp.swap(p_function => 'app.tg_follow_up_items_guard()',
  p_from => $x$  if old.status <> 'open' then$x$,
  p_to => $x$  if app.is_only_erased(to_jsonb(old), to_jsonb(new), array['note']) then
    return new;
  end if;
  if old.status <> 'open' then$x$);
select pg_temp.swap(p_function => 'app.tg_referrals_status()',
  p_from => $x$  if old.status <> 'waiting'
$x$, p_to => $x$  if app.is_only_erased(to_jsonb(old), to_jsonb(new), array['cancel_reason']) then
    return new;
  end if;
  if old.status <> 'waiting'
$x$);
-- A part that is switched off keeps its records; the person's details go from them all the same.
select pg_temp.swap(p_function => 'app.tg_p4_write_guard()',
  p_from => $x$  if tg_nargs > 0 and not app.module_on(v_tenant, tg_argv[0]) then$x$,
  p_to => $x$  if tg_nargs > 0 and tg_op = 'UPDATE' and coalesce(current_setting('app.erasing', true), '') = 'on' then
    return new;
  end if;
  if tg_nargs > 0 and not app.module_on(v_tenant, tg_argv[0]) then$x$);

-- The activity log says that words were taken away, not which.
select pg_temp.swap(p_function => 'app.tg_activity_log()',
  p_from => $x$  foreach v_key in array v_hidden loop$x$,
  p_to => $x$  if tg_op = 'UPDATE' and app.is_erasing() then
    v_hidden := array(select jsonb_object_keys(v_changed_new));
  end if;
  foreach v_key in array v_hidden loop$x$);

-- ---------------------------------------------------------------- the words themselves
-- p_ids: the customer and every record merged into it. p_mobiles: their own numbers, for records that carry only a
-- number. A record that belongs to another customer is never touched, also when it has the same number.
create function app.erase_customer_words(p_tenant uuid, p_ids uuid[], p_mobiles text[]) returns void
language plpgsql set search_path to ''
as $$
declare
  v_jobs  uuid[] := array(select j.id from public.jobs j where j.tenant_id = p_tenant and j.customer_id = any (p_ids));
  v_leads uuid[] := array(select l.id from public.leads l where l.tenant_id = p_tenant
                            and (l.customer_id = any (p_ids) or l.converted_job_id = any (v_jobs) or (l.customer_id is null and l.mobile = any (p_mobiles))));
  v_plans uuid[] := array(select r.id from public.recurring_plans r where r.tenant_id = p_tenant and r.customer_id = any (p_ids));
begin
  perform set_config('app.erasing', 'on', true);

  -- Leads and calls. There is nobody left to call, so an open lead ends.
  update public.leads l
  set mobile = null, name = null, area_text = null, pin_code = null, notes = null, next_call_at = null, erased_at = now(),
      status = case when l.status in ('new', 'follow_up') then 'closed_not_interested' else l.status end,
      closed_reason = case when l.status in ('new', 'follow_up') then 'Customer removed' when l.closed_reason is not null then 'Removed' end
  where l.tenant_id = p_tenant and l.id = any (v_leads) and l.erased_at is null;
  update public.lead_calls k set note = null, reason = case when k.reason is not null then 'Removed' end
  where k.tenant_id = p_tenant and (k.note is not null or k.reason is not null)
    and (k.lead_id = any (v_leads) or k.follow_up_item_id in (select f.id from public.follow_up_items f where f.tenant_id = p_tenant and f.customer_id = any (p_ids)));
  update public.follow_up_items f set note = null where f.tenant_id = p_tenant and f.customer_id = any (p_ids) and f.note is not null;

  -- Bookings from the customer's page, codes and messages that were sent.
  update public.booking_requests b set mobile = null, pin_code = null, ip_address = null, erased_at = now()
  where b.tenant_id = p_tenant and b.erased_at is null
    and (b.customer_id = any (p_ids) or b.job_id = any (v_jobs) or (b.customer_id is null and b.job_id is null and b.mobile = any (p_mobiles)));
  delete from booking_private.sessions s where s.tenant_id = p_tenant and s.mobile = any (p_mobiles);
  update public.sms_log s set to_mobile = null, body_shown = 'Removed', erased_at = now()
  where s.tenant_id = p_tenant and s.erased_at is null
    and (s.customer_id = any (p_ids) or s.job_id = any (v_jobs) or (s.customer_id is null and s.job_id is null and s.to_mobile = any (p_mobiles)));
  update public.sms_otps o set mobile = null, erased_at = now()
  where o.tenant_id = p_tenant and o.erased_at is null
    and (o.customer_id = any (p_ids) or o.job_id = any (v_jobs) or (o.customer_id is null and o.job_id is null and o.mobile = any (p_mobiles)));
  update public.notifications n set params = n.params || jsonb_build_object('customer', 'Removed')
  where n.tenant_id = p_tenant and n.record_type = 'customers' and n.record_id = any (p_ids) and n.params ? 'customer';

  -- Complaints and ratings keep their numbers and dates.
  update public.complaints c set description = 'Removed', resolution_note = case when c.resolution_note is not null then 'Removed' end
  where c.tenant_id = p_tenant and c.customer_id = any (p_ids);
  update public.complaint_updates u set note = null
  where u.tenant_id = p_tenant and u.note is not null and u.complaint_id in (select c.id from public.complaints c where c.tenant_id = p_tenant and c.customer_id = any (p_ids));
  update public.ratings r set comment = null where r.tenant_id = p_tenant and r.job_id = any (v_jobs) and r.comment is not null;
  -- A rating link that was not used yet would bring new words.
  update public.rating_links l set revoked_at = now() where l.tenant_id = p_tenant and l.job_id = any (v_jobs) and l.used_at is null and l.revoked_at is null;

  -- Orders that are over: what was asked for and every reason in own words. An order that is still open keeps what the
  -- work needs.
  update public.jobs j
  set needs_text = 'Removed', requested_window = null, defer_offer = null, verification_note = null, proof_note = null,
      defer_reason_text = case when j.defer_reason = 'other' then 'Removed' end,
      cancel_reason_text = case when j.cancel_reason = 'other' then 'Removed' end,
      redo_reason = case when j.redo_reason is not null then 'Removed' end
  where j.tenant_id = p_tenant and j.id = any (v_jobs) and (j.completed_at is not null or j.cancelled_at is not null);
  update public.job_custom_values v set value_text = null, value_number = null, value_date = null, delete_reason = null
  where v.tenant_id = p_tenant
    and v.job_id in (select j.id from public.jobs j where j.tenant_id = p_tenant and j.id = any (v_jobs) and (j.completed_at is not null or j.cancelled_at is not null));
  update public.job_stage_history h set reason_text = null where h.tenant_id = p_tenant and h.job_id = any (v_jobs) and h.reason_text is not null;
  update public.offline_changes o set payload = '{}' where o.tenant_id = p_tenant and o.job_id = any (v_jobs);
  update public.offline_conflicts o set overwritten_value = '{}', winning_value = '{}' where o.tenant_id = p_tenant and o.job_id = any (v_jobs);

  -- Recurring orders: the plan itself is ended by its own rule.
  update public.recurring_plan_calls k set reason_text = case when k.declined_reason = 'other' then 'Removed' end
  where k.tenant_id = p_tenant and k.plan_id = any (v_plans) and k.reason_text is not null;
  update public.recurring_plan_changes k set reason = 'Removed' where k.tenant_id = p_tenant and k.plan_id = any (v_plans) and k.reason is not null;

  -- Reasons in own words that hang on the customer.
  update public.customer_flags f set remove_reason = 'Removed' where f.tenant_id = p_tenant and f.customer_id = any (p_ids) and f.remove_reason is not null;
  update public.customer_addresses a set delete_reason = null where a.tenant_id = p_tenant and a.customer_id = any (p_ids) and a.delete_reason is not null;
  update public.customer_notes n set delete_reason = null where n.tenant_id = p_tenant and n.customer_id = any (p_ids) and n.delete_reason is not null;
  update public.attachments a set delete_reason = null
  where a.tenant_id = p_tenant and (a.customer_id = any (p_ids) or a.job_id = any (v_jobs)) and a.delete_reason <> 'Upload did not finish';
  update public.recycle_bin b set delete_reason = null
  where b.tenant_id = p_tenant and b.customer_id = any (p_ids) and b.delete_reason <> 'Upload did not finish';
  update public.free_delivery_entitlements e set reason = 'Removed', removed_reason = case when e.removed_reason is not null then 'Removed' end
  where e.tenant_id = p_tenant and e.customer_id = any (p_ids);
  update public.compensations c set decline_reason = 'Removed' where c.tenant_id = p_tenant and c.customer_id = any (p_ids) and c.decline_reason is not null;
  update public.referrals r set cancel_reason = 'Removed' where r.tenant_id = p_tenant and (r.new_customer_id = any (p_ids) or r.referrer_customer_id = any (p_ids)) and r.cancel_reason is not null;

  perform set_config('app.erasing', '', true);
end;
$$;
revoke all on function app.is_erasing() from public;
revoke all on function app.is_only_erased(jsonb, jsonb, text[]) from public;
-- The guards that ask this run as whoever changes the row.
grant execute on function app.is_erasing() to authenticated, service_role;
grant execute on function app.is_only_erased(jsonb, jsonb, text[]) to authenticated, service_role;
revoke all on function app.tg_refuse_change_but_erase() from public;
grant execute on function app.tg_refuse_change_but_erase() to service_role;
revoke all on function app.erase_customer_words(uuid, uuid[], text[]) from public;

-- Every number that is theirs: the mobile and the second number, of the customer and of the records merged into it. A
-- second number that somebody else who is still a customer has too is left out: it may be about them.
create function app.customer_numbers(p_tenant uuid, p_ids uuid[]) returns text[]
language sql stable set search_path to ''
as $$
  select coalesce(array_agg(distinct x.n), '{}') from (
    select c.mobile as n from public.customers c where c.tenant_id = p_tenant and c.id = any (p_ids)
    union all
    select c.alternate_phone from public.customers c where c.tenant_id = p_tenant and c.id = any (p_ids)
      and not exists (select 1 from public.customers o where o.tenant_id = p_tenant and o.mobile = c.alternate_phone and o.id <> all (p_ids))
      and not exists (select 1 from public.customers o where o.tenant_id = p_tenant and o.alternate_phone = c.alternate_phone and o.id <> all (p_ids) and o.status = 'active')) x
  where x.n is not null
$$;
revoke all on function app.customer_numbers(uuid, uuid[]) from public;

-- An order that came in without a number has a record of its own. When the number turns out to be a customer's, the
-- order goes there, and the record that is left behind is that same person: when nothing but the order hung on it, it is
-- merged, so that a removal reaches it. A record that holds more (another order, a note, a flag, a person, a record merged
-- into it) stays as it is: a person merges it by hand, which takes all of that along. Not for an AI assistant, which may
-- never merge. And when somebody is merging or removing the record at this moment, they finish it.
create function app.customer_left_behind(p_tenant uuid, p_customer uuid, p_target uuid, p_staff uuid) returns void
language plpgsql security definer set search_path to ''
as $$
begin
  if p_target = p_customer or app.session_is_ai_connector() then
    return;
  end if;
  perform 1 from public.customers s where s.tenant_id = p_tenant and s.id = p_customer and s.mobile is null and s.status = 'active' for update skip locked;
  if not found
     or exists (select 1 from public.jobs j where j.tenant_id = p_tenant and j.customer_id = p_customer and j.cancelled_at is null)
     or exists (select 1 from public.customer_notes n where n.tenant_id = p_tenant and n.customer_id = p_customer)
     or exists (select 1 from public.customer_flags f where f.tenant_id = p_tenant and f.customer_id = p_customer)
     or exists (select 1 from public.customer_people o where o.tenant_id = p_tenant and o.customer_id = p_customer)
     or exists (select 1 from public.customers m where m.tenant_id = p_tenant and m.merged_into_customer_id = p_customer) then
    return;
  end if;
  update public.customers c set status = 'merged', merged_into_customer_id = p_target, merged_at = now(), merged_by = p_staff
  where c.tenant_id = p_tenant and c.id = p_customer;
  perform app.log_activity(p_tenant, 'customers.customer.merged', 'customers', p_customer, null,
    jsonb_build_object('customer_id', p_customer, 'status', 'active'),
    jsonb_build_object('customer_id', p_customer, 'merged_into_customer_id', p_target, 'reason', 'The number of the order is this customer''s', 'moved', '{}'::jsonb));
end;
$$;
revoke all on function app.customer_left_behind(uuid, uuid, uuid, uuid) from public;

select pg_temp.swap(p_function => 'public.set_job_mobile(uuid, text)',
  p_from => $x$  update public.customers set last_job_at = greatest($x$,
  p_to => $x$  perform app.customer_left_behind(v_job.tenant_id, v_job.customer_id, v_target, v_caller.staff_id);
  update public.customers set last_job_at = greatest($x$);

-- What a phone sends late for an order of a removed customer is answered, and its words are not kept.
create function app.tg_offline_changes_erased() returns trigger
language plpgsql security definer set search_path to ''
as $$
begin
  if app.is_job_erased(new.tenant_id, (select j.customer_id from public.jobs j where j.tenant_id = new.tenant_id and j.id = new.job_id)) then
    new.payload := '{}';
  end if;
  return new;
end;
$$;
revoke all on function app.tg_offline_changes_erased() from public;
create trigger offline_changes_erased before insert on public.offline_changes
  for each row execute function app.tg_offline_changes_erased();

select pg_temp.swap(p_function => 'public.anonymise_customer(uuid, text, text)',
  p_from => $x$  v_ids    uuid[];
$x$, p_to => $x$  v_ids    uuid[];
  v_numbers text[];
$x$);
select pg_temp.swap(p_function => 'public.anonymise_customer(uuid, text, text)',
  p_from => $x$  where c.tenant_id = v_tenant and (c.id = p_customer_id or c.merged_into_customer_id = p_customer_id);$x$,
  p_to => $x$  where c.tenant_id = v_tenant and (c.id = p_customer_id or c.merged_into_customer_id = p_customer_id);
  v_numbers := app.customer_numbers(v_tenant, v_ids);$x$);
-- A file of an order is the person's too, when it was added before the order came to this customer.
select pg_temp.swap(p_function => 'public.anonymise_customer(uuid, text, text)',
  p_from => $x$where f.tenant_id = v_tenant and f.customer_id = any (v_ids) and f.erased_at is null$x$,
  p_to => $x$where f.tenant_id = v_tenant and f.erased_at is null
      and (f.customer_id = any (v_ids) or f.job_id in (select j.id from public.jobs j where j.tenant_id = v_tenant and j.customer_id = any (v_ids)))$x$);
select pg_temp.swap(p_function => 'public.anonymise_customer(uuid, text, text)',
  p_from => $x$  v_counts := app.customer_reference_counts(v_tenant, p_customer_id);$x$,
  p_to => $x$  perform app.erase_customer_words(v_tenant, v_ids, v_numbers);

  v_counts := app.customer_reference_counts(v_tenant, p_customer_id);$x$);

drop function pg_temp.swap(regprocedure, text, text);
