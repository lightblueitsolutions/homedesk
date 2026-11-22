-- Jobs: one server-only door for every job change (coordinator, 22 Nov 2026), the same design as
-- PR 5's access_action. The HomeDesk server passes the person's live session and the visitor's
-- internet address, verified from the hosting platform's own headers. This call then acts as that
-- session (so every permission and rule applies exactly as for the person), records the address
-- for this transaction, and runs the job action. The activity log therefore keeps the real address
-- of every job change. Signed-in users cannot call it; only the server can.

create or replace function public.jobs_action(p_session_id uuid, p_ip inet, p_action text, p_args jsonb)
returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v      jsonb := coalesce(p_args, '{}'::jsonb);
  v_job  uuid;
  v_out  jsonb;
begin
  perform app.auth_act_as_session(p_session_id);
  perform app.auth_note_visitor_ip(p_ip);
  v_job := nullif(v ->> 'job_id', '')::uuid;

  case p_action
    when 'create_first_entry' then
      v_out := public.create_first_entry(v -> 'entry');
    when 'create_quick_entry' then
      v_out := public.create_quick_entry((v ->> 'button_id')::uuid, (v ->> 'branch_id')::uuid, v ->> 'mobile',
                                         coalesce((v ->> 'is_number_pending')::boolean, false), v ->> 'customer_name');
    when 'confirm_pending_lead' then
      perform public.confirm_pending_lead(v_job);
    when 'move_job_stage' then
      perform public.move_job_stage(v_job, (v ->> 'stage_id')::uuid, v ->> 'reason_text');
    when 'decide_verification' then
      perform public.decide_verification(v_job, (v ->> 'approve')::boolean, v ->> 'note',
                                         coalesce(v ->> 'reject_outcome', 'cancel'));
    when 'cancel_job' then
      v_out := to_jsonb(public.cancel_job(v_job, v ->> 'reason', v ->> 'reason_text'));
    when 'decide_cancellation' then
      perform public.decide_cancellation(v_job, (v ->> 'approve')::boolean, v ->> 'note');
    when 'set_job_dispatch' then
      perform public.set_job_dispatch(v_job, v -> 'dispatch');
    when 'update_job_request' then
      perform public.update_job_request(v_job, v -> 'patch');
    when 'set_job_mobile' then
      v_out := to_jsonb(public.set_job_mobile(v_job, v ->> 'mobile'));
    when 'set_job_custom_value' then
      perform public.set_job_custom_value(v_job, (v ->> 'field_id')::uuid, v -> 'value', v ->> 'reason');
    when 'add_job_attachment' then
      v_out := to_jsonb(public.add_job_attachment(v_job, v ->> 'purpose', v ->> 'storage_path', v ->> 'file_name',
                                                  v ->> 'mime_type', (v ->> 'size_bytes')::integer));
    when 'restore_recycle_bin_item' then
      perform public.restore_recycle_bin_item((v ->> 'item_id')::uuid);
    when 'save_job_settings' then
      -- Company job rules (DL-011, DL-012): the Owner only, as for every company setting.
      if not app.is_owner() then
        perform app.jobs_fail('not_allowed', 'Only the Owner can change the job rules.', '42501');
      end if;
      update public.tenant_settings
      set pending_auto_cancel_at = (v ->> 'auto_cancel_at')::time,
          is_completion_assigned_only = (v ->> 'is_completion_assigned_only')::boolean
      where tenant_id = app.current_tenant_id();
    else
      perform app.jobs_fail('value_invalid', 'Unknown job action.', '22023');
  end case;
  return jsonb_build_object('ok', true, 'data', v_out);
end;
$$;

comment on function public.jobs_action(uuid, inet, text, jsonb) is
  'Server only: runs one job action as the person of a live session, logging the verified visitor address.';

revoke execute on function public.jobs_action(uuid, inet, text, jsonb) from public, anon, authenticated;
grant execute on function public.jobs_action(uuid, inet, text, jsonb) to service_role;
