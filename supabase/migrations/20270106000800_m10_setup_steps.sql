-- M10: the set-up steps of a new company (Phase 4 section 5, DL-6423). A step counts as done only after its
-- screen was opened. What companies have marked until now stays as it is.
alter table public.tenant_setup add column opened_steps text[] not null default '{}'
  check (opened_steps <@ array['company', 'branch', 'workspaces', 'payment_modes', 'transport', 'staff', 'templates', 'incentive']);
comment on column public.tenant_setup.opened_steps is 'Steps whose screen the Super Admin has opened: only those can be marked done.';

create or replace function pg_temp.swap(p_function regprocedure, p_from text, p_to text) returns void language plpgsql as $$
declare
  v_def   text := pg_get_functiondef(p_function);
  v_found integer := (length(v_def) - length(replace(v_def, p_from, ''))) / length(p_from);
begin
  if v_found <> 1 then
    raise exception 'set-up steps: % has "%" % times, expected once', p_function, p_from, v_found;
  end if;
  execute replace(v_def, p_from, p_to);
end;
$$;
select pg_temp.swap('public.setup_wizard_mark(uuid, inet, text, text)',
$a$  if p_action = 'skip' then
$a$, $a$  if p_action = 'open' then
    update public.tenant_setup set opened_steps = opened_steps || p_step
    where tenant_id = v_tenant and not p_step = any (opened_steps);
    return jsonb_build_object('outcome', 'ok');
  end if;
  if p_action = 'skip' then
$a$);
select pg_temp.swap('public.setup_wizard_mark(uuid, inet, text, text)',
$a$  if p_action <> 'done' then return jsonb_build_object('outcome', 'invalid'); end if;
$a$, $a$  if p_action <> 'done' then return jsonb_build_object('outcome', 'invalid'); end if;
  if not p_step = any (v_row.opened_steps) then
    return jsonb_build_object('outcome', 'open_first');
  end if;
$a$);
drop function pg_temp.swap(regprocedure, text, text);
