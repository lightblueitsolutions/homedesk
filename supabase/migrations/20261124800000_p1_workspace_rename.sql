-- Workspace rename (DL-430). Ibrahim could not rename a workspace from Settings, Workspaces.
-- The name was already writable with "Manage settings" (row level security, unique per tenant,
-- 2 to 60 characters, every change in the activity log), so renaming needs no new permission.
--
-- This migration closes one gap found while adding it: the job number prefix could still be
-- changed after jobs existed. Job numbers are stored on each job, so old numbers would keep the
-- old prefix, and a second workspace could then take the freed prefix, start again at 000001 and
-- collide with an existing job number. Like the workspace type (Phase 1 section 5.1), the prefix
-- is now fixed once the workspace has a job. Applies to everyone, super admin included.

create or replace function app.tg_workspaces_prefix_locked() returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  if new.job_number_prefix is distinct from old.job_number_prefix
     and exists (select 1 from public.jobs j where j.tenant_id = old.tenant_id and j.workspace_id = old.id) then
    raise exception 'The job number prefix cannot change once the workspace has a job.' using errcode = '23514';
  end if;
  return new;
end;
$$;

comment on function app.tg_workspaces_prefix_locked() is
  'Before update of job_number_prefix: refused once the workspace has a job, so job numbers stay unique and readable (DL-430).';

revoke execute on function app.tg_workspaces_prefix_locked() from public, anon, authenticated;

create trigger workspaces_prefix_locked before update of job_number_prefix on public.workspaces
  for each row execute function app.tg_workspaces_prefix_locked();
