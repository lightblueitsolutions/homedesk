-- Card TC-P21M2-11 (DL-5422). Merging two customers failed with "Location history cannot be changed" as
-- soon as an address of the record that goes away ever got a map point. The merge moves every table that
-- points at a customer, except the ones that are only ever added to; the location history is one of those,
-- but it has a guard of its own and so was not recognised.
-- It now stays with the old record like the other histories. It is read and erased through the address,
-- which moves, so nothing is lost and nothing stays behind when the customer is removed. The guard itself
-- is untouched. No stored row is changed.
create or replace function app.stays_on_merge(p_table regclass) returns boolean
language plpgsql stable set search_path = '' as $$
begin
  return app.is_append_only(p_table)
      or p_table in ('public.wallets'::regclass, 'public.location_changes'::regclass);
end;
$$;
