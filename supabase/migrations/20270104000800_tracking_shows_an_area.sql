-- When only the pin code of an address is known, its map point is the middle of that area. The
-- customer's tracking map and the map on the dispatch page marked it as the delivery address
-- (DL-6218). The pages are now told that it is an area. No stored row is changed.
create function pg_temp.m8t_swap(p_function regprocedure, p_from text, p_to text) returns void language plpgsql as $$
declare
  v_def   text := pg_get_functiondef(p_function);
  v_found integer := (length(v_def) - length(replace(v_def, p_from, ''))) / length(p_from);
begin
  if v_found <> 1 then
    raise exception 'tracking area: % has "%" % times, expected once', p_function, p_from, v_found;
  end if;
  execute replace(v_def, p_from, p_to);
end;
$$;

select pg_temp.m8t_swap(f, $f$jsonb_build_object('latitude', v_addr.latitude, 'longitude', v_addr.longitude) end$f$,
  $t$jsonb_build_object('latitude', v_addr.latitude, 'longitude', v_addr.longitude,
                                                'is_area', coalesce(v_addr.location_source = 'pincode_centre', false)) end$t$)
from unnest(array['app.p4_tracking_page_inner(text, inet, boolean)', 'public.field_dispatch_options(uuid)']::regprocedure[]) f;

drop function pg_temp.m8t_swap(regprocedure, text, text);
