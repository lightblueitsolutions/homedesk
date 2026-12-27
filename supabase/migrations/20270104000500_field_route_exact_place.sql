-- The route on the phone led to the middle of a pin code area when a customer's exact place is not
-- known (DL-6215). The phone home now says where a place comes from, so the route can use the words
-- of the address instead. Read only; no stored row is changed.

-- Swaps one piece of a function that other work also changes; stops when it is not there exactly once.
create function pg_temp.m8f_swap(p_function regprocedure, p_from text, p_to text) returns void language plpgsql as $$
declare
  v_def   text := pg_get_functiondef(p_function);
  v_found integer := (length(v_def) - length(replace(v_def, p_from, ''))) / length(p_from);
begin
  if v_found <> 1 then
    raise exception 'field route: % has "%" % times, expected once', p_function, p_from, v_found;
  end if;
  execute replace(v_def, p_from, p_to);
end;
$$;

select pg_temp.m8f_swap('public.field_home()',
  $f$'latitude', a.latitude, 'longitude', a.longitude,$f$,
  $t$'pin_code', a.pin_code, 'latitude', a.latitude, 'longitude', a.longitude,
                 'location_source', a.location_source,$t$);
