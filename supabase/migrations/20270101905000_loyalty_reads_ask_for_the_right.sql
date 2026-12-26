-- Points, prepaid balance, free delivery and the offers settings open only with the right to them (DL-6220):
--   1. a customer's points and prepaid balance, and the link that shows them (TC-P22M13-01)
--   2. a customer's free delivery, the points, vouchers and memberships on an order, and the offers
--      settings (TC-P22M13-02)
-- Every check answers yes or no. Limits by location stay as they are (DL-5244). No stored row is changed.

-- Swaps one piece of a function that other work also changes; stops when it is not there exactly once.
create or replace function pg_temp.right_swap(p_function regprocedure, p_from text, p_to text) returns void language plpgsql as $$
declare
  v_def   text := pg_get_functiondef(p_function);
  v_found integer := (length(v_def) - length(replace(v_def, p_from, ''))) / length(p_from);
begin
  if v_found <> 1 then
    raise exception 'loyalty rights: % has "%" % times, expected once', p_function, p_from, v_found;
  end if;
  execute replace(v_def, p_from, p_to);
end;
$$;

select pg_temp.right_swap(x.f, x.k || ' = ''full''', x.k || ' is not distinct from ''full''')
from (values
  ('app.can_read_loyalty()'::regprocedure, 'app.permission_scope(''customers.view'')'),
  ('app.can_read_loyalty()', 'app.permission_scope(''loyalty.redeem_points'')'),
  ('app.can_read_wallets()', 'app.permission_scope(''customers.view'')'),
  ('public.offers_customer(uuid)', '(select app.permission_scope(''customers.view''))')) x(f, k);

-- What an order shows of points, vouchers and memberships is for people with the right to see orders,
-- and for who does that order.
select pg_temp.right_swap(f, 'if v_job.id is null or not (app.can_see_branch_for(v_job.branch_id, ''loyalty'')',
  'if v_job.id is null or not coalesce(app.has_permission(''jobs.view_queue'') or v_job.id = any (app.my_job_ids_for(''loyalty'')), false)
     or not (app.can_see_branch_for(v_job.branch_id, ''loyalty'')')
from unnest(array['public.points_for_job(uuid)', 'public.vouchers_for_job(uuid)', 'public.memberships_for_job(uuid)']::regprocedure[]) f;

-- The offers settings are for who may open their screen.
select pg_temp.right_swap('public.offers_settings()', 'if v_tenant is null then',
  'if v_tenant is null or not coalesce(app.may_setting(''delivery_offers'', ''view''), false) then');

drop function pg_temp.right_swap(regprocedure, text, text);
