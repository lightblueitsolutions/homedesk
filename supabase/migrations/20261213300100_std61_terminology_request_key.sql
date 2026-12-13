-- Standard 6.1 §8.7 (DL-3322): the Terminology save goes through the one-time key door. The §22 AI
-- Assistant migration (20261213100000) wrote the list out in full and so dropped
-- save_terminology, which 20261212300100 had added. Put it back the same additive way: the list is
-- extended as it stands, so other threads' additions stay.
do $do$
declare
  v_list text[] := app.request_key_rpc_functions();
begin
  if not ('save_terminology' = any (v_list)) then
    execute format(
      $f$create or replace function app.request_key_rpc_functions() returns text[]
         language sql immutable set search_path = '' as $b$ select %L::text[] $b$$f$,
      v_list || array['save_terminology']);
  end if;
end;
$do$;
