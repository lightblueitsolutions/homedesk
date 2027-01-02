-- Points and bill numbers are counted once (DL-6051, card TC-P22M13-33). No row changes.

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

-- Month-end statement: "paid with points" is what customers paid with points. An advance that was given back as points
-- was never paid with them.
select pg_temp.swap(p_function => 'public.report_month_statement(date, date, uuid, text)',
  p_from => $x$         coalesce(sum(x.received) filter (where m.base_key = 'loyalty_points'), 0)
    into v_modes, v_points
  from (select p.payment_mode_id, sum(p.received_amount) as received,$x$,
  p_to => $x$         coalesce(sum(x.paid) filter (where m.base_key = 'loyalty_points'), 0)
    into v_modes, v_points
  from (select p.payment_mode_id, sum(p.received_amount) as received, sum(p.received_amount) filter (where p.counts_as <> 'refund') as paid,$x$);

-- One invoice number stands once on an order. What was typed wrong is put right on its own line; a line that was taken
-- down to nothing does not count.
create function app.money_number_stands(p_job public.jobs, p_number text, p_except uuid default null) returns boolean
language sql stable set search_path to ''
as $$
  select exists (select 1 from public.invoice_rows r
                 where r.tenant_id = p_job.tenant_id and r.job_id = p_job.id and r.row_kind = 'invoice'
                   and lower(regexp_replace(r.invoice_number, '\s', '', 'g')) = lower(regexp_replace(p_number, '\s', '', 'g')) and r.id is distinct from p_except
                   and r.amount + coalesce((select sum(c.amount) from public.invoice_rows c where c.tenant_id = r.tenant_id and c.corrects_row_id = r.id), 0) > 0)
$$;
revoke all on function app.money_number_stands(public.jobs, text, uuid) from public;

select pg_temp.swap(p_function => 'app.money_add_invoice_row(jsonb)',
  p_from => $x$  perform app.money_lock_branch(v_job.branch_id);
$x$,
  p_to => $x$  perform app.money_lock_branch(v_job.branch_id);
  if app.money_number_stands(v_job, v_number) then
    perform app.jobs_fail('invoice_number_used', 'This invoice number is already on this order. Correct that line instead.');
  end if;
$x$);
select pg_temp.swap(p_function => 'app.money_set_invoice_number(jsonb)',
  p_from => $x$  update public.invoice_rows set invoice_number$x$,
  p_to => $x$  perform app.money_lock_branch(v_job.branch_id);
  if app.money_number_stands(v_job, v_number, v_row.id) then
    perform app.jobs_fail('invoice_number_used', 'This invoice number is already on this order. Correct that line instead.');
  end if;
  update public.invoice_rows set invoice_number$x$);
-- A line that was taken down to nothing is not raised again while its number stands on another line.
select pg_temp.swap(p_function => 'app.money_correct_invoice_row(jsonb)',
  p_from => $x$  perform app.money_lock_branch(v_job.branch_id);
$x$,
  p_to => $x$  perform app.money_lock_branch(v_job.branch_id);
  if v_delta > 0 and v_net = 0 and app.money_number_stands(v_job, v_row.invoice_number, v_row.id) then
    perform app.jobs_fail('invoice_number_used', 'This invoice number is already on this order. Correct that line instead.');
  end if;
$x$);

drop function pg_temp.swap(regprocedure, text, text);
