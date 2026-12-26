-- Standard 6.1 §3.7 / §8.7 (Ibrahim's answer 2, 12 Dec 2026): one Terminology screen where every
-- company, new and existing, changes its words: the location word (one and many), the location
-- head, the customer word (one and many) and the front-desk word. The words stay in the same
-- tenant_settings columns; only the door is new. DL-3320, DL-3321, card TC-P9M613-02.

create or replace function public.save_terminology(p_words jsonb) returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
  v_cust1  text := app.admin_text(p_words, 'customer_label_singular');
  v_cust2  text := app.admin_text(p_words, 'customer_label_plural');
  v_desk   text := app.admin_text(p_words, 'front_desk_label');
begin
  if v_tenant is null or app.current_staff_id() is null then
    perform app.admin_fail('not_signed_in', 'Not signed in.', '42501');
  end if;
  if not app.is_owner() then
    perform app.admin_fail('not_allowed', 'Only the Super Admin changes the company''s words.', '42501');
  end if;
  if v_cust1 is null or v_cust2 is null or char_length(v_cust1) not between 2 and 40
     or char_length(v_cust2) not between 2 and 40 then
    perform app.admin_fail('customer_label_invalid', 'Give the customer word, one and many, 2 to 40 characters.');
  end if;
  if v_desk is null or char_length(v_desk) not between 2 and 40 then
    perform app.admin_fail('desk_label_invalid', 'Give the front-desk word, 2 to 40 characters.');
  end if;
  -- The location and head words keep their own checks (2 to 40, never "Brand"): the same function
  -- the location word screen used (20261211300000).
  perform app.admin_save_branch_words(p_words);
  update public.tenant_settings
  set customer_label_singular = v_cust1, customer_label_plural = v_cust2, front_desk_label = v_desk
  where tenant_id = v_tenant
    and (customer_label_singular, customer_label_plural, front_desk_label)
        is distinct from (v_cust1, v_cust2, v_desk);
  return jsonb_build_object('ok', true);
end;
$$;

comment on function public.save_terminology(jsonb) is
  'Standard 6.1 §8.7: the Super Admin saves the company''s words (location, head, customer, front desk) in one step. DL-3320.';

revoke execute on function public.save_terminology(jsonb) from public, anon, service_role;
grant execute on function public.save_terminology(jsonb) to authenticated;

-- Saves through the one-time key door (standard step 10): a repeated save with the same key saves
-- nothing. The list is extended as it stands, so other threads' additions stay.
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
