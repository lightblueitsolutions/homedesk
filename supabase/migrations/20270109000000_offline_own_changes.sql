-- A job worked from start to finish without a connection stays finished (DL-5262).
-- The phone sends its changes in the order they were made. Its own start, saved a moment ago, was read as
-- "somebody changed this job later", so the completion made after it was put aside for review and the job
-- stayed open. The same for a second note. "The latest change wins" stays exactly as it was for every change
-- of another person. Nothing stored changes.

-- One completion carries two things, the stage and the note, and each can meet a change of somebody else. So one
-- change can leave a line for each of them on the review list. (With one line for both, the second one was refused,
-- and the phone could send nothing more.)
alter table public.offline_conflicts add constraint offline_conflicts_change_and_kind_key unique (tenant_id, client_change_id, change_kind);
alter table public.offline_conflicts drop constraint offline_conflicts_tenant_id_client_change_id_key;

-- Is the job's present stage the one this person's own earlier offline change gave it?
-- (Earlier: a change the phone made before the one that is judged, never a newer one that arrived first. That change
-- won over everything somebody else did before it, so the one made after it is later than all of that too, whatever
-- the phone had seen in between.)
create function app.offline_own_stage(p_job public.jobs, p_staff uuid, p_at timestamptz) returns boolean
language sql stable set search_path = ''
as $$
  select exists (
    select 1 from public.offline_changes c
    where c.tenant_id = p_job.tenant_id and c.job_id = p_job.id and c.created_by = p_staff
      and c.change_kind in ('start', 'complete') and c.outcome = 'applied' and c.outcome_key is null
      and c.changed_offline_at <= p_at
      and c.synced_at = p_job.stage_changed_at)
$$;

-- Did somebody else change the job's proof note after this moment?
create function app.offline_others_note(p_job public.jobs, p_staff uuid, p_at timestamptz) returns boolean
language sql stable set search_path = ''
as $$
  select exists (
    select 1 from public.job_value_changes h
    where h.tenant_id = p_job.tenant_id and h.job_id = p_job.id and h.what = 'proof_note'
      and h.created_at > p_at and h.created_by is distinct from p_staff)
$$;

-- Is the job's present note the one this person's own earlier offline change wrote?
create function app.offline_own_note(p_job public.jobs, p_staff uuid, p_at timestamptz) returns boolean
language sql stable set search_path = ''
as $$
  select exists (
    select 1 from public.offline_changes c
    where c.tenant_id = p_job.tenant_id and c.job_id = p_job.id and c.created_by = p_staff
      and c.change_kind = 'note' and c.outcome = 'applied' and c.outcome_key is null
      and c.changed_offline_at <= p_at
      and c.payload ->> 'note' = p_job.proof_note
      -- The same words can come from somebody else too: then it is not the person's own any more.
      and not app.offline_others_note(p_job, p_staff, c.synced_at))
$$;

-- Would these words replace a proof note that somebody else wrote, or a clearing somebody else made after them?
create function app.offline_replaces_others_note(p_job public.jobs, p_staff uuid, p_note text, p_at timestamptz) returns boolean
language sql stable set search_path = ''
as $$
  select p_note is not null and p_job.proof_note is distinct from p_note and case
    when p_job.proof_note is null then app.offline_others_note(p_job, p_staff, p_at)
    -- Words nobody is known for (written before the History kept them) count as somebody else's.
    else not exists (
      select 1 from public.job_value_changes mine
      where mine.tenant_id = p_job.tenant_id and mine.job_id = p_job.id and mine.what = 'proof_note'
        and mine.new_value = p_job.proof_note and mine.created_by = p_staff
        and not app.offline_others_note(p_job, p_staff, mine.created_at))
    end
$$;

-- The proof note the job has now, with the time it was written (what a line of the review list shows).
create function app.offline_note_value(p_job public.jobs) returns jsonb
language sql stable set search_path = ''
as $$
  select jsonb_build_object('note', p_job.proof_note, 'changed_at', coalesce((
    select max(h.created_at) from public.job_value_changes h
    where h.tenant_id = p_job.tenant_id and h.job_id = p_job.id and h.what = 'proof_note'), p_job.updated_at))
$$;

revoke all on function app.offline_own_stage(public.jobs, uuid, timestamptz) from public, anon, authenticated;
revoke all on function app.offline_others_note(public.jobs, uuid, timestamptz) from public, anon, authenticated;
revoke all on function app.offline_own_note(public.jobs, uuid, timestamptz) from public, anon, authenticated;
revoke all on function app.offline_replaces_others_note(public.jobs, uuid, text, timestamptz) from public, anon, authenticated;
revoke all on function app.offline_note_value(public.jobs) from public, anon, authenticated;

create function pg_temp.offline_swap(p_from text, p_to text) returns void language plpgsql as $$
declare
  v_def text := pg_get_functiondef('app.offline_apply(jsonb)'::regprocedure);
begin
  if array_length(string_to_array(v_def, p_from), 1) is distinct from 2 then
    raise exception 'The place to change was not found once: %', p_from;
  end if;
  execute replace(v_def, p_from, p_to);
end;
$$;
-- The change starts from what the phone last knew: its own earlier change counts as known.
select pg_temp.offline_swap(
  '    v_tag := app.field_stage_tag(v_job);',
  '    if v_base_at is distinct from v_job.stage_changed_at and app.offline_own_stage(v_job, v_caller.staff_id, v_at) then
      v_base_at := v_job.stage_changed_at;
    end if;
    v_tag := app.field_stage_tag(v_job);');
-- Somebody else completed the job first: the words that came with this completion are kept for review.
select pg_temp.offline_swap(
  '      v_outcome := ''applied'';
      v_reason := ''already_done'';
    elsif v_base_at is distinct from',
  '      v_outcome := ''applied'';
      v_reason := ''already_done'';
      if v_kind = ''complete'' and v_note is not null and v_job.proof_note is distinct from v_note then
        v_conflict := app.offline_conflict(v_job, v_key, ''note'', jsonb_build_object(''note'', v_note, ''changed_at'', v_at),
                                           app.offline_note_value(v_job), v_at);
      end if;
    elsif v_base_at is distinct from');
-- A completion can carry a proof note. When somebody else wrote theirs later, theirs stays and the job is completed
-- all the same. When theirs is older, or they only cleared the note, the phone's note is the one that stays. Either
-- way the note that lost is kept for review (before, somebody else's note was replaced unseen).
select pg_temp.offline_swap(
  '          perform app.field_complete(v_job.id, v_note);',
  '          if not app.offline_replaces_others_note(v_job, v_caller.staff_id, v_note, v_at) then
            perform app.field_complete(v_job.id, v_note);
          elsif v_job.proof_note is not null and app.offline_others_note(v_job, v_caller.staff_id, v_at) then
            perform app.field_complete(v_job.id, null);
            v_conflict := app.offline_conflict(v_job, v_key, ''note'', jsonb_build_object(''note'', v_note, ''changed_at'', v_at),
                                               app.offline_note_value(v_job), v_at);
          else
            perform app.field_complete(v_job.id, v_note);
            v_conflict := app.offline_conflict(v_job, v_key, ''note'', app.offline_note_value(v_job),
                                               jsonb_build_object(''note'', v_note, ''changed_at'', v_at), v_at);
          end if;');
select pg_temp.offline_swap(
  '    if v_job.proof_note is not distinct from v_note then',
  '    if v_has_base and v_job.proof_note is distinct from v_base and app.offline_own_note(v_job, v_caller.staff_id, v_at) then
      v_base := v_job.proof_note;
    end if;
    if v_job.proof_note is not distinct from v_note then');
drop function pg_temp.offline_swap(text, text);
