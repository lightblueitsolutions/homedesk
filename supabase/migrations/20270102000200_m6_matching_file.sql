-- M6, bill matching: a saved result as a PDF, Excel or CSV file (Phase 2 section 11.4, DL-6003).
--
-- The file is written by the reports' own writers, from the same saved rows as the page. Asking for one
-- needs Insights in the company's plan and both rights at that location, matching and "Export data", and
-- is in the audit trail like every other downloaded report.
create function public.reconciliation_may_download(p_id uuid) returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select not coalesce(app.session_is_ai_connector(), false) and app.module_on(app.current_tenant_id(), 'insights') and exists (
    select 1 from public.reconciliation_uploads u
    where u.id = p_id and u.tenant_id = app.current_tenant_id()
      and u.branch_id = any (app.branch_ids_with('insights.reconciliation_upload'))
      and u.branch_id = any (app.branch_ids_with('insights.export_data')))
$$;
revoke all on function public.reconciliation_may_download(uuid) from public, anon, service_role;
grant execute on function public.reconciliation_may_download(uuid) to authenticated;

create function app.reconciliation_file(p_args jsonb) returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_u public.reconciliation_uploads;
begin
  if coalesce(p_args ->> 'id', '') !~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
     or coalesce(p_args ->> 'format', '') not in ('pdf', 'xlsx', 'csv') then
    perform app.admin_fail('value_invalid', 'Not valid.', '22023');
  end if;
  if not public.reconciliation_may_download((p_args ->> 'id')::uuid) then
    perform app.admin_fail('not_allowed', 'You may not download this.', '42501');
  end if;
  select * into v_u from public.reconciliation_uploads u where u.id = (p_args ->> 'id')::uuid;
  perform app.log_activity(v_u.tenant_id, 'insights.report.exported', 'reconciliation_uploads', v_u.id, v_u.branch_id, null,
    jsonb_build_object('report', 'bill_matching', 'format', p_args ->> 'format', 'from', v_u.compared_from, 'to', v_u.compared_to,
      'rows', (select count(*) from public.reconciliation_rows r where r.tenant_id = v_u.tenant_id and r.upload_id = v_u.id)));
  return jsonb_build_object('id', v_u.id);
end;
$$;
revoke all on function app.reconciliation_file(jsonb) from public, anon, authenticated, service_role;

create or replace function public.reconciliation_action(p_session_id uuid, p_ip inet, p_action text, p_args jsonb) returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform app.auth_act_as_session(p_session_id);
  perform app.auth_note_visitor_ip(p_ip);
  if app.current_staff_id() is null or coalesce(app.session_is_ai_connector(), false) then
    perform app.admin_fail('not_allowed', 'You may not do this.', '42501');
  end if;
  if jsonb_typeof(p_args) is not distinct from 'object' then
    case p_action
      when 'compare' then return app.reconciliation_compare(p_args);
      when 'file' then return app.reconciliation_file(p_args);
      else null;
    end case;
  end if;
  perform app.admin_fail('value_invalid', 'Not valid.', '22023');
  return null;
end;
$$;
