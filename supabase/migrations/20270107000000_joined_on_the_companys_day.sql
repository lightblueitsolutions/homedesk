-- Somebody added without a joining date joined on the company's day, not on the day of the world's clock,
-- which in India is still yesterday until half past five in the morning (DL-6227). Nothing stored changes.
create function pg_temp.day_swap(p_function regprocedure, p_from text, p_to text) returns void language plpgsql as $$
declare
  v_def text := pg_get_functiondef(p_function);
begin
  if array_length(string_to_array(v_def, p_from), 1) is distinct from 2 then
    raise exception 'The place to change was not found once in %', p_function;
  end if;
  execute replace(v_def, p_from, p_to);
end;
$$;
select pg_temp.day_swap('app.admin_save_staff(jsonb)', 'coalesce(v_joined, current_date)', 'coalesce(v_joined, app.tenant_today(v_tenant), current_date)');
drop function pg_temp.day_swap(regprocedure, text, text);
