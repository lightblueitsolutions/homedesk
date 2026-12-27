-- The parts of M10 follow the rules that recurring orders and the win-back list brought:
-- the full company download (docs/reports.md section 6, DL-6429), the points reminder and the
-- vouchers that were given (docs/win-back-and-scorecards.md, DL-6428), and the removal of a company (DL-6430).
-- Functions only: no table and no row of a company changes.
create or replace function pg_temp.swap(p_function regprocedure, p_from text, p_to text) returns void language plpgsql as $$
declare
  v_def   text := pg_get_functiondef(p_function);
  v_found integer := (length(v_def) - length(replace(v_def, p_from, ''))) / length(p_from);
begin
  if v_found <> 1 then
    raise exception 'M10 repairs: % has "%" % times, expected once', p_function, p_from, v_found;
  end if;
  execute replace(v_def, p_from, p_to);
end;
$$;

-- ------------------------------------------------------------------ 1. the company download
-- What was typed about a customer whose details are removed is not read any more: the pages of
-- recurring orders leave it out, and so does the copy.
select pg_temp.swap('app.company_export_columns(text)', '           when ty = ''jsonb'' then',
  '           when (p_table, c) in ((''recurring_plan_calls'', ''reason_text''), (''recurring_plan_changes'', ''reason''))
             then format(''case when not exists (select 1 from public.recurring_plans p join public.customers k on k.tenant_id = p.tenant_id and k.id = p.customer_id where p.tenant_id = t.tenant_id and p.id = t.plan_id and k.status = ''''anonymised'''') then t.%I end'', c)
           when ty = ''jsonb'' then');
-- A photo or document that the staff removed is not in it, also while it can still be brought back.
select pg_temp.swap('app.company_export_columns(text)', 'format(''case when t.%I is null and exists', 'format(''case when %s and exists');
select pg_temp.swap('app.company_export_columns(text)', 'case p_table when ''attachments'' then ''erased_at'' else ''removed_at'' end,',
  'case p_table when ''attachments'' then ''t.erased_at is null and t.deleted_at is null'' else ''t.removed_at is null'' end,');
select pg_temp.swap('app.company_export_copy(uuid, uuid)', 'where a.tenant_id = $2 and a.erased_at is null', 'where a.tenant_id = $2 and a.erased_at is null and a.deleted_at is null');

-- ------------------------------------------------------------------ 2. "Do not contact"
-- Points that end: no number, no words and no note of a reminder for a customer with such a flag, and
-- that customer is not on the list of reminders. The page of the customer still says what ends.
select pg_temp.swap('app.points_expiry_reminder(uuid, uuid)', '  v_said   record;
', '  v_said   record;
  v_quiet  boolean := app.win_back_no_contact(p_customer_id);
');
select pg_temp.swap('app.points_expiry_reminder(uuid, uuid)', 'if v_seen and v_cust.mobile is not null then', 'if v_seen and not v_quiet and v_cust.mobile is not null then');
select pg_temp.swap('app.points_expiry_reminder(uuid, uuid)', '''number'', case when v_seen then', '''no_contact'', v_quiet, ''number'', case when v_seen and not v_quiet then');
-- A customer without a name is called by the company's own word, as in every other message.
select pg_temp.swap('app.points_expiry_reminder(uuid, uuid)', '''customer name'', coalesce(v_cust.name, '''')', '''customer name'', coalesce(app.customer_called(v_cust), '''')');
select pg_temp.swap('public.points_expiring()', 'and h.status = ''active''', 'and h.status = ''active'' and not app.win_back_no_contact(h.id)');
select pg_temp.swap('app.points_note_reminder(jsonb)', '  perform app.log_activity(', '  if (v_what ->> ''no_contact'')::boolean then
    perform app.jobs_fail(''no_contact'', ''This customer asked not to be contacted.'');
  end if;
  perform app.log_activity(');
-- The vouchers that were given say it with each voucher.
select pg_temp.swap('app.customer_gifts(uuid, uuid)', '''job_number'', j.job_number)', '''job_number'', j.job_number, ''no_contact'', app.win_back_no_contact(p_customer_id))');

-- ------------------------------------------------------------------ 3. removing a company
-- A recurring order names its approval file and the file names its recurring order: the first lets go,
-- so that both can be removed.
select pg_temp.swap('app.p4_remove_tenant_data(uuid)', '  for v_pass in 1..30 loop
', '  update public.recurring_plans set approval_attachment_id = null where tenant_id = p_tenant and approval_attachment_id is not null;
  for v_pass in 1..30 loop
');

drop function pg_temp.swap(regprocedure, text, text);
