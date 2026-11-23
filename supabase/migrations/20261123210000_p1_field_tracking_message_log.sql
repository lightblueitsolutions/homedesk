-- Field module: the dispatch screen's "Send tracking link" is written in the job's message log
-- (DL-137 point 4), so the Messages panel shows every message opened from a job. The messaging
-- module's template path ({tracking link} in a template) already logs as "template".

alter table public.message_log drop constraint message_log_kind_check;
alter table public.message_log add constraint message_log_kind_check
  check (kind in ('template', 'rating_link', 'google_review', 'tracking_link'));
alter table public.message_log add constraint message_log_tracking_link_check
  check (kind <> 'tracking_link' or template_id is null);

create or replace function public.field_action(p_session_id uuid, p_ip inet, p_action text, p_payload jsonb)
returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_job uuid;
  v_out jsonb;
begin
  perform app.auth_act_as_session(p_session_id);
  perform app.auth_note_visitor_ip(p_ip);
  if app.current_staff_id() is null then
    raise exception 'Not signed in.' using errcode = '42501', hint = 'not_signed_in';
  end if;
  if p_action not in ('location', 'consent', 'history_setting') then
    begin
      v_job := (p_payload ->> 'job_id')::uuid;
    exception when others then
      v_job := null;
    end;
    if v_job is null then
      raise exception 'Unknown job.' using errcode = '22023', hint = 'value_invalid';
    end if;
  end if;
  case p_action
    when 'dispatch' then
      return app.field_dispatch(v_job, coalesce(p_payload -> 'dispatch', '{}'::jsonb),
                                p_payload ->> 'clash_reason', coalesce((p_payload ->> 'move')::boolean, true));
    when 'start' then
      -- A van already out on another order needs a reason here too (re-review B3).
      perform set_config('homedesk.clash_reason', coalesce(btrim(p_payload ->> 'clash_reason'), ''), true);
      v_out := app.field_start(v_job);
      perform set_config('homedesk.clash_reason', '', true);
      return v_out;
    when 'complete' then
      return app.field_complete(v_job, p_payload ->> 'proof_note');
    when 'tracking_link' then
      v_out := app.field_issue_tracking_link(v_job);
      -- Logged only once the link was made (a refused send raised above and logs nothing).
      perform app.msg_log((select j from public.jobs j where j.id = v_job), 'tracking_link',
                          null::public.message_templates);
      return v_out;
    when 'location' then
      return jsonb_build_object('stored', app.field_record_location(
        (p_payload ->> 'latitude')::numeric, (p_payload ->> 'longitude')::numeric,
        nullif(p_payload ->> 'accuracy_m', '')::numeric::integer, nullif(p_payload ->> 'recorded_at', '')::timestamptz));
    when 'consent' then
      return app.field_set_consent((p_payload ->> 'consent')::boolean);
    when 'history_setting' then
      return app.field_set_history_kept((p_payload ->> 'keep')::boolean);
    else
      raise exception 'Unknown action.' using errcode = '22023', hint = 'value_invalid';
  end case;
end;
$$;
