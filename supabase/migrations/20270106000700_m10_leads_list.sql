-- M10: every lead as a list that can be read, filtered and downloaded (Phase 2 section 4.5 rule 3,
-- DL-6422, card TC-P22M10-03). A fourth view of the report "Leads", with the reader and the files of
-- 20261231000100 and 20261231000500. It opens for the people who see "All leads" at a location, and only for
-- that location; downloading needs "Export data", and each file is in the audit trail.

-- The number of a lead is shown to everybody who may see all leads, on the page All leads as well. The phone
-- and the name of a customer keep their rule: such a column says so with this guard.
alter table app.report_columns drop constraint report_columns_guard_check;
alter table app.report_columns add constraint report_columns_guard_check check (guard in ('money', 'customer', 'report'));
comment on column app.report_columns.guard is
  'money, customer: only for people with that right. report: a phone or name that everybody who may open the report may see; in a text, words typed by a person, in which a phone number is hidden too when the company hides numbers.';

-- Words typed by a person, without the phone numbers in them: ten digits or more, or nine that stand together or
-- start with 0 or +, whatever space or sign stands between them and in the digits of any script used in India.
-- A date, an amount such as 1,50,000 and a range such as 10000-20000 are set apart first and stay. When in
-- doubt it hides.
create function app.report_typed(p_text text, p_mask boolean) returns text
language plpgsql immutable
set search_path = ''
as $$
declare
  c_edge  constant text := E'\uE000';
  c_digit constant text := E'[0-9\u0660-\u0669\u06F0-\u06F9\u0966-\u096F\u0D66-\u0D6F]';
  c_gap   constant text := E'[\\s\u00A0\u2000-\u2015\u202F\u2060\u2212\uFEFF_.,/()-]{0,3}';
  v text;
begin
  if p_text is null or not p_mask or char_length(regexp_replace(p_text, replace(c_digit, '[', '[^'), '', 'g')) < 9 then
    return p_text;
  end if;
  v := replace(p_text, c_edge, '');
  v := regexp_replace(v, '(?<![0-9][-./]?)(?:(?:19|20)[0-9]{2}-(?:0[1-9]|1[0-2])-(?:0[1-9]|[12][0-9]|3[01])|'
    || '(?:0?[1-9]|[12][0-9]|3[01])([-./])(?:0?[1-9]|1[0-2])\1(?:(?:19|20)[0-9]{2}|[0-9]{2}))(?![-./]?[0-9])', c_edge || '\&' || c_edge, 'g');
  v := regexp_replace(v, '(?<![0-9],?)[0-9]{1,3}(?:,[0-9]{2,3})*,[0-9]{3}(?!,?[0-9])', c_edge || '\&' || c_edge, 'g');
  v := regexp_replace(v, E'(?<![0-9]-?)([0-9]{1,4}000)( ?[-\u2013\u2014] ?)([0-9]{1,4}000)(?!-?[0-9])', c_edge || '\1' || c_edge || '\2' || c_edge || '\3' || c_edge, 'g');
  v := regexp_replace(v, format('\+?%1$s(?:%2$s%1$s){9,}|\+(?:%2$s%1$s){8,}|(?<!%1$s)0(?:%2$s%1$s){8,}|%1$s{9,}', c_digit, c_gap), '••••', 'g');
  return replace(v, c_edge, '');
end;
$$;
revoke all on function app.report_typed(text, boolean) from public, anon, authenticated;

create or replace function pg_temp.swap(p_function regprocedure, p_from text, p_to text) returns void language plpgsql as $$
declare
  v_def   text := pg_get_functiondef(p_function);
  v_found integer := (length(v_def) - length(replace(v_def, p_from, ''))) / length(p_from);
begin
  if v_found <> 1 then
    raise exception 'leads list: % has "%" % times, expected once', p_function, p_from, v_found;
  end if;
  execute replace(v_def, p_from, p_to);
end;
$$;
select pg_temp.swap('app.report_plan(text, jsonb, text[])',
  $a$c.value_type not in ('customer', 'phone')) or v_customer)$a$,
  $a$c.value_type not in ('customer', 'phone')) or c.guard = 'report' or v_customer)$a$);
select pg_temp.swap('app.report_plan(text, jsonb, text[])',
  $a$      when 'phone' then format('app.report_phone(%s, $12)', v_c.expr)
$a$, $a$      when 'phone' then format('app.report_phone(%s, $12)', v_c.expr)
      when 'text' then case v_c.guard when 'report' then format('app.report_typed(%s, $12)', v_c.expr) else v_c.expr end
$a$);
drop function pg_temp.swap(regprocedure, text, text);

insert into app.reports (report_key, sort_order, group_key, parent_key, kind, permission_keys, area, module_key, needs_insights,
                         source, date_kind, base_where, branch_expr, workspace_expr, staff_where, order_by)
values
  ('leads_list', 2630, 'leads', 'leads', 'table', '{leads.import_assign}', 'leads', 'leads', false,
        'public.leads v', 'range', 'v.tenant_id = $1 and v.created_at >= $5 and v.created_at < $6',
        'v.branch_id', 'v.interested_workspace_id', 'v.owner_staff_id = $8', 'v.created_at desc, v.id');

insert into app.report_columns (report_key, sort_order, column_key, value_type, expr, choice_key, guard) values
  ('leads_list', 1, 'entered_at', 'datetime', 'v.created_at', null, null),
  ('leads_list', 2, 'branch', 'branch', 'v.branch_id', null, null),
  ('leads_list', 3, 'lead', 'text', 'v.name', null, 'report'),
  ('leads_list', 4, 'phone', 'phone', 'v.mobile', null, 'report'),
  ('leads_list', 5, 'lead_status', 'choice', 'v.status', 'lead_status', null),
  ('leads_list', 6, 'person', 'person', 'v.owner_staff_id', null, null),
  ('leads_list', 7, 'workspace', 'name', 'v.interested_workspace_id', null, null),
  ('leads_list', 8, 'source', 'choice', 'v.source', 'lead_source', null),
  ('leads_list', 9, 'campaign', 'text', 'v.campaign_name', null, 'report'),
  ('leads_list', 10, 'area', 'text', 'v.area_text', null, 'report'),
  ('leads_list', 11, 'pin', 'text', 'v.pin_code', null, null),
  ('leads_list', 12, 'next_call', 'datetime', 'case when v.status in (''new'', ''follow_up'') then coalesce(v.next_call_at, v.created_at) end', null, null),
  ('leads_list', 13, 'not_answered', 'int', 'v.unanswered_attempts', null, null),
  ('leads_list', 14, 'order', 'order', '(select j.job_number from public.jobs j where j.tenant_id = v.tenant_id and j.id = v.converted_job_id)', null, null),
  ('leads_list', 15, 'converted_at', 'datetime', 'v.converted_at', null, null),
  ('leads_list', 16, 'closed_reason', 'text', 'v.closed_reason', null, 'report'),
  ('leads_list', 17, 'note', 'text', 'v.notes', null, 'report');
