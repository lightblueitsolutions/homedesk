-- M4B (DL-5938). The order page says how exact the place of its address is, for "Open map".
begin;
\ir _fixtures.psql

select no_plan();

create function pg_temp.source_seen(p_user uuid, p_job uuid) returns text language plpgsql as $$
begin
  perform pg_temp.login_as(p_user);
  return coalesce(public.job_sheet(p_job) -> 'address' ->> 'location_source', 'none');
exception when others then
  return sqlstate;
end;
$$;
select j.id as job, j.address_id as address from public.jobs j
where j.tenant_id = :tenant_a and j.branch_id = :a_branch_parent and j.address_id is not null
order by j.job_number limit 1 \gset
-- The place of an address, set the way the product sets it (app.locate_point says who writes it).
create function pg_temp.place(p_address uuid, p_source text) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', '', true);
  update public.customer_addresses set map_link = null where id = p_address and map_link is not null;
  perform set_config('app.locate_point', 'on', true);
  update public.customer_addresses set latitude = 9.98, longitude = 76.28, location_source = p_source where id = p_address;
  perform set_config('app.locate_point', '', true);
end;
$$;
select pg_temp.place(:'address', 'pincode_centre');
select is(pg_temp.source_seen(:a_reception, :'job'), 'pincode_centre', 'the page is told that the place is only the middle of the PIN code area');
select pg_temp.place(:'address', 'customer_link');
select is(pg_temp.source_seen(:a_reception, :'job'), 'customer_link', 'and that it is the exact place');
select isnt(pg_temp.source_seen(:b_owner, :'job'), 'customer_link', 'another company learns nothing');

select * from finish();
rollback;
