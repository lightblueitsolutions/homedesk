-- Standard 8.1 §7.2 and §5.7 "Set-up counter" (DL-5873, card TC-P22M13-31): the staff list shows the state of each
-- person's two-step sign-in, and the role page how many of its people have set it up. Both are worked out when they
-- are read, never kept. Changes no row.
create function app.two_factor_status(p_staff_id uuid, p_email_ready boolean) returns text
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_tf     jsonb := app.two_factor_state(p_staff_id, p_email_ready);
  v_user   uuid;
  v_status text;
begin
  select sp.user_id, sp.status into v_user, v_status from public.staff_profiles sp where sp.id = p_staff_id;
  return case
    when v_status = 'disabled' or v_tf ->> 'mode' = 'off'
         or v_tf ->> 'mode' = 'optional' and not (v_tf ->> 'user_on')::boolean then 'not_required'
    when app.two_factor_ready(v_tf, v_user) then 'set_up'
    -- In force, and the days that were given are over. Who has never signed in is asked at the first sign-in.
    when v_tf ->> 'mode' = 'mandatory' and v_tf ->> 'starts_at' is null 
         and exists (select 1 from app_auth.sign_in_state st where st.user_id = v_user and st.last_signed_in_at is not null) then 'overdue'
    else 'not_set_up' end;
end;
$$;
revoke all on function app.two_factor_status(uuid, boolean) from public, anon, authenticated;

create function public.staff_two_factor_states(p_email_ready boolean default false)
returns jsonb
language sql stable security definer
set search_path = ''
as $$
  -- One object {person: state}, because a list of rows would be cut at 1,000.
  select coalesce(jsonb_object_agg(sp.id, app.two_factor_status(sp.id, p_email_ready)), '{}')
  from public.staff_profiles sp
  where sp.tenant_id = (select app.current_tenant_id()) and (select app.session_user_id()) is not null
    and ((select app.is_owner())
         or ((select app.has_permission('access.manage_staff')) and sp.id = any ((select app.my_seeable_staff_ids())::uuid[])
             and not app.auth_is_owner_role(sp.role_id)))
$$;
comment on function public.staff_two_factor_states(boolean) is
  'not_required, set_up, not_set_up or overdue, for each person whom the reader may manage (standard 8.1 §7.2).';
revoke all on function public.staff_two_factor_states(boolean) from public, anon;
grant execute on function public.staff_two_factor_states(boolean) to authenticated, service_role;

create or replace function pg_temp.swap(p_function regprocedure, p_from text, p_to text) returns void language plpgsql as $$
declare
  v_def   text := pg_get_functiondef(p_function);
  v_found integer := (length(v_def) - length(replace(v_def, p_from, ''))) / length(p_from);
begin
  if v_found <> 1 then
    raise exception 'two-step states: % has "%" % times, expected once', p_function, p_from, v_found;
  end if;
  execute replace(v_def, p_from, p_to);
end;
$$;
-- The page says whether email can be sent, as for the staff list, so that both count the same people. The page of
-- before, which does not, goes on working.
select pg_temp.swap('public.access_role_two_factor(uuid)',
  'access_role_two_factor(p_role_id uuid)', 'access_role_two_factor(p_role_id uuid, p_email_ready boolean default true)');
drop function public.access_role_two_factor(uuid);
revoke all on function public.access_role_two_factor(uuid, boolean) from public, anon;
grant execute on function public.access_role_two_factor(uuid, boolean) to authenticated, service_role;
select pg_temp.swap('public.access_role_two_factor(uuid,boolean)',
$a$                            -- What the reader can give,$a$,
$a$                            -- The set-up counter (DL-5873): people who can sign in, or will.
                            'people', (select count(*) from public.staff_profiles p where p.role_id = r.id and p.status <> 'disabled'),
                            'people_ready', (select count(*) from public.staff_profiles p where p.role_id = r.id and p.status <> 'disabled'
                                             and app.two_factor_ready(app.two_factor_state(p.id, p_email_ready), p.user_id)),
                            -- What the reader can give,$a$);
drop function pg_temp.swap(regprocedure, text, text);
