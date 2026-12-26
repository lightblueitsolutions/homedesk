-- M4B, card TC-P22M4-22 (DL-5937). A first entry that named a workspace of nobody, or of another company,
-- was answered "ok" and made no order; the customer and the address it carried were kept. Now it is refused
-- before anything is made, with the answer an own workspace gets that this location does not offer.
-- No row changes.

create function pg_temp.change_function(p_function regprocedure, p_find text, p_put text, p_times integer default 1) returns void
language plpgsql as $$
declare
  v_def text := pg_get_functiondef(p_function);
begin
  if array_length(string_to_array(v_def, p_find), 1) is distinct from p_times + 1 then
    raise exception 'The place to change was not found % time(s) in %', p_times, p_function;
  end if;
  execute replace(v_def, p_find, p_put);
end;
$$;

select pg_temp.change_function('app.jobs_create_entry(jsonb, uuid)',
$find$    perform app.jobs_fail('workspace_required', 'Switch on at least one workspace.');
  end if;
$find$,
$put$    perform app.jobs_fail('workspace_required', 'Switch on at least one workspace.');
  end if;
  if (select count(*) from public.workspaces w where w.tenant_id = v_caller.tenant_id and w.id = any (v_workspaces))
     <> cardinality(v_workspaces) then
    perform app.jobs_fail('workspace_invalid', 'This branch does not offer that workspace.');
  end if;
$put$);

drop function pg_temp.change_function(regprocedure, text, text, integer);
