-- M4B (DL-5925). A location's place on the map comes from its map link, else from the centre of its PIN
-- code (Phase 1 section 4.5), the same rule as a customer's address. A short link is opened by the
-- server before it is saved. No stored location is changed: the rule works from the next save.
-- Where the place came from is stored with it: the centre of a PIN code is never taken for the exact door.
alter table public.branches add column location_source text
  constraint branches_location_source_check check (location_source in ('map_link', 'pincode_centre'));
comment on column public.branches.location_source is
  'Where latitude and longitude came from: map_link = the exact place, pincode_centre = only near it (DL-5925). Empty: no place, or saved before this was kept.';
create function app.tg_branches_point() returns trigger
language plpgsql set search_path = '' as $$
declare
  v_lat numeric;
  v_lng numeric;
begin
  select c.latitude, c.longitude into v_lat, v_lng from app.coords_from_map_link(new.map_link) c;
  if v_lat is not null then
    new.latitude := v_lat;
    new.longitude := v_lng;
    new.location_source := 'map_link';
  elsif new.latitude is null
        or (tg_op = 'UPDATE' and (new.map_link is distinct from old.map_link or new.pin_code is distinct from old.pin_code)) then
    select pc.latitude, pc.longitude into v_lat, v_lng from public.pincode_centres pc where pc.pin_code = new.pin_code;
    new.latitude := v_lat;
    new.longitude := v_lng;
    new.location_source := case when v_lat is not null then 'pincode_centre' end;
  end if;
  return new;
end;
$$;
revoke all on function app.tg_branches_point() from public, anon;
create trigger branches_point before insert or update of map_link, pin_code, latitude, longitude on public.branches
  for each row execute function app.tg_branches_point();
