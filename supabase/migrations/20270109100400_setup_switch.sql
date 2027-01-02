-- The switch for the set-up steps (standard 2.5, DL-5867). A company that has started can show them again and put them away.
-- "Not started yet" stays tenant_setup.finished_at: only that holds the Super Admin in the steps (public.my_landing_path).
-- A long read must not make every page wait behind this: rather fail and go again.
set local lock_timeout = '5s';

alter table public.tenant_settings add column is_setup_shown boolean not null default false;
comment on column public.tenant_settings.is_setup_shown is 'The Super Admin shows the set-up steps again after the start. Changed by the Super Admin, on the company page.';

create or replace function pg_temp.swap(p_function regprocedure, p_from text, p_to text) returns void language plpgsql as $$
declare
  v_def   text := pg_get_functiondef(p_function);
  v_found integer := (length(v_def) - length(replace(v_def, p_from, ''))) / length(p_from);
begin
  if v_found <> 1 then
    raise exception 'set-up switch: % has "%" % times, expected once', p_function, p_from, v_found;
  end if;
  execute replace(v_def, p_from, p_to);
end;
$$;
select pg_temp.swap('public.setup_wizard_mark(uuid, inet, text, text)',
$a$  -- No row: a company set up by hand before onboarding existed (or by a seed) counts as finished.
  if not found or v_row.finished_at is not null then return jsonb_build_object('outcome', 'finished'); end if;
$a$, $a$  -- No row: a company set up by hand before onboarding existed (or by a seed) counts as finished.
  if not found or v_row.finished_at is not null then
    if p_action = 'show' then
      insert into public.tenant_setup (tenant_id, finished_at) values (v_tenant, now()) on conflict (tenant_id) do nothing;
      update public.tenant_settings set is_setup_shown = true where tenant_id = v_tenant and not is_setup_shown;
      return jsonb_build_object('outcome', 'ok');
    end if;
    if not exists (select 1 from public.tenant_settings ts where ts.tenant_id = v_tenant and ts.is_setup_shown) then
      return jsonb_build_object('outcome', 'finished');
    end if;
    if p_action = 'finish' then
      update public.tenant_settings set is_setup_shown = false where tenant_id = v_tenant;
      return jsonb_build_object('outcome', 'ok');
    end if;
  elsif p_action = 'show' then
    return jsonb_build_object('outcome', 'ok');
  end if;
$a$);
drop function pg_temp.swap(regprocedure, text, text);
