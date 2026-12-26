-- The shared wallet page shows free delivery as the customer's page does (DL-6416): for which work, and until
-- when or with no end. It showed the last end date only, so an offer with no end was not there at all.
-- "free_delivery_until" stays for a page that was opened before the update. No record is changed.
set local lock_timeout = '5s';

do $$
declare
  v_def  text := pg_get_functiondef('app.p4_wallet_shared_inner(text)'::regprocedure);
  v_from text := '    ''free_delivery_until'', (';
begin
  if (length(v_def) - length(replace(v_def, v_from, ''))) / length(v_from) <> 1 then
    raise exception 'the shared wallet: the free delivery line was not found once';
  end if;
  execute replace(v_def, v_from, '    ''free_delivery'', coalesce((
      select jsonb_agg(jsonb_build_object(
               ''workspaces'', (select coalesce(jsonb_agg(w.display_name order by w.sort_order, w.display_name), ''[]''::jsonb)
                              from public.workspaces w where w.tenant_id = f.tenant_id and w.id = any (f.workspace_ids)),
               ''ends_at'', f.ends_at) order by f.ends_at nulls first, f.created_at)
      from public.free_delivery_entitlements f
      where f.tenant_id = v_link.tenant_id and f.customer_id = any (v_family)
        and f.removed_at is null and (f.ends_at is null or f.ends_at > now())), ''[]''::jsonb),
' || v_from);
end;
$$;
