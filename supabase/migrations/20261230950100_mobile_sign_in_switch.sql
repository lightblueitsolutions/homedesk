-- Mobile sign-in is switched on only when every number belongs to one person (DL-5256, card TC-P22M4-17).
-- A number that two people have signs in neither, so switching it on could take the mobile sign-in of a
-- person at another company away. Now it stays off, and the Super Admin gets the list of the company's own
-- people whose number must change. No existing row changes.

-- One lock orders the switch and the saves: the switch holds it alone, a save that brings a number into use
-- shares it. So neither can look while the other is halfway, here or at another company.
create function app.mobile_sign_in_clashes(p_tenant uuid) returns jsonb
language sql stable security definer
set search_path = ''
as $$
  with mine as (
    select s.id, s.full_name, s.mobile, count(*) over (partition by s.mobile) as holders,
           exists (select 1 from public.staff_profiles o
                   join public.tenant_settings ts on ts.tenant_id = o.tenant_id and ts.is_mobile_sign_in_on
                   where o.mobile = s.mobile and o.tenant_id <> p_tenant and o.status <> 'disabled') as is_used
    from public.staff_profiles s where s.tenant_id = p_tenant and s.status <> 'disabled')
  select coalesce(jsonb_agg(jsonb_build_object('id', m.id, 'name', m.full_name, 'mobile', m.mobile,
                                               'why', case when m.is_used then 'used' else 'twice' end)
                            order by m.mobile, m.full_name, m.id), '[]')
  from mine m where m.is_used or m.holders > 1;
$$;
comment on function app.mobile_sign_in_clashes(uuid) is
  'The people of a company whose mobile number is used for sign-in at another one, or by two of its own people.';
revoke all on function app.mobile_sign_in_clashes(uuid) from public, anon, authenticated;

create or replace function app.mobile_signs_in_elsewhere(p_tenant uuid, p_mobile text) returns boolean
language plpgsql volatile security definer
set search_path = ''
as $$
begin
  perform pg_advisory_xact_lock_shared(hashtextextended('homedesk.mobile_sign_in', 0));
  perform pg_advisory_xact_lock(hashtextextended('homedesk.staff_mobile:' || p_mobile, 0));
  return exists (select 1 from public.tenant_settings ts where ts.tenant_id = p_tenant and ts.is_mobile_sign_in_on)
     and exists (select 1 from public.staff_profiles s
                 join public.tenant_settings ts on ts.tenant_id = s.tenant_id and ts.is_mobile_sign_in_on
                 where s.mobile = p_mobile and s.tenant_id <> p_tenant and s.status <> 'disabled');
end;
$$;

create or replace function pg_temp.swap(p_function regprocedure, p_from text, p_to text) returns void language plpgsql as $$
declare
  v_def   text := pg_get_functiondef(p_function);
  v_found integer := (length(v_def) - length(replace(v_def, p_from, ''))) / length(p_from);
begin
  if v_found <> 1 then
    raise exception 'mobile sign-in switch: % has "%" % times, expected once', p_function, p_from, v_found;
  end if;
  execute replace(v_def, p_from, p_to);
end;
$$;

-- The Super Admin's own row first (a save of that person holds it before it asks for the lock), then the
-- lock, then the setting: "is it on already" is read when nobody else can be changing it.
select pg_temp.swap('public.sign_in_action(uuid, inet, text, jsonb)', '  v_name   text;
begin', '  v_name   text;
  v_clashes jsonb;
begin');
select pg_temp.swap('public.sign_in_action(uuid, inet, text, jsonb)',
  '    select * into v_old from public.tenant_settings where tenant_id = v_tenant for update;
    update public.tenant_settings set is_mobile_sign_in_on = v_on',
  '    perform 1 from public.staff_profiles sp where sp.id = v_me for key share;
    perform pg_advisory_xact_lock(hashtextextended(''homedesk.mobile_sign_in'', 0));
    select * into v_old from public.tenant_settings where tenant_id = v_tenant for update;
    if v_on and not v_old.is_mobile_sign_in_on then
      v_clashes := app.mobile_sign_in_clashes(v_tenant);
      if v_clashes <> ''[]''::jsonb then
        return jsonb_build_object(''is_mobile_sign_in_on'', false, ''must_change'', v_clashes);
      end if;
    end if;
    update public.tenant_settings set is_mobile_sign_in_on = v_on');
drop function pg_temp.swap(regprocedure, text, text);

-- The switch is the only way: a signed-in person cannot write the setting itself.
create function app.tg_mobile_sign_in_guard() returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if app.is_untrusted() then
    raise exception 'Mobile sign-in is switched in Sign-in Rules.' using errcode = '42501';
  end if;
  return new;
end;
$$;
revoke all on function app.tg_mobile_sign_in_guard() from public, anon, authenticated;
create trigger tenant_settings_mobile_sign_in before update of is_mobile_sign_in_on on public.tenant_settings
  for each row when (new.is_mobile_sign_in_on is distinct from old.is_mobile_sign_in_on)
  execute function app.tg_mobile_sign_in_guard();
