-- The Pay Later list (DL-5743): an account with a corrected payment is followed entry by entry, and the database worked
-- out anew how to look up its entries for each customer. That took five times as long as following them. It now keeps
-- one plan for every customer, and looks up what an entry corrects one entry at a time, so that plan stays quick
-- whatever else the company has.
-- The rule itself, its answer and its rights are unchanged. No row is touched.
-- Whoever writes this function again must keep both (99_m3_pay_later_speed asks for them).
CREATE OR REPLACE FUNCTION app.money_pay_later_lines(p_tenant_id uuid, p_customer_id uuid)
 RETURNS TABLE(place integer, payment_id uuid, job_id uuid, branch_id uuid, charged_at timestamp with time zone, settled numeric, written_off numeric, unpaid numeric)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
declare
  v_root     uuid := (select coalesce(c.merged_into_customer_id, c.id) from public.customers c
                      where c.tenant_id = p_tenant_id and c.id = p_customer_id);
  -- The orders: their entry, the account they are owed on now, and what is unpaid.
  v_lines    uuid[] := '{}';
  v_wallets  uuid[] := '{}';
  v_unpaid   numeric[] := '{}';
  -- What was paid or written off: by which entry, on which account, for which order (0: for none yet), and how much.
  v_part_by  uuid[] := '{}';
  v_part_at  uuid[] := '{}';
  v_part_on  integer[] := '{}';
  v_part_off boolean[] := '{}';
  v_parts    numeric[] := '{}';
  v_free     integer[] := '{}';
  -- Accounts that were merged into another, and that other one.
  v_gone     uuid[] := '{}';
  v_went     uuid[] := '{}';
  v_wallet   uuid;
  v_row      record;
  v_line     integer;
  i          integer;
  v_left     numeric;
  v_take     numeric;
begin
  for v_row in
    select e.id, e.entry_kind as kind, e.wallet_id, e.other_wallet_id, e.amount, o.id as target_id, o.entry_kind as target_kind
    from public.wallet_entries e
    -- Each looked up on its own for one entry ("offset 0"): the kept plan must never read a whole company for one customer.
    left join lateral (select k.corrects_payment_id from public.payments k
                       where k.tenant_id = e.tenant_id and k.id = e.payment_id and k.corrects_payment_id is not null offset 0) p on true
    left join lateral (select x.id, x.entry_kind, x.created_at from public.wallet_entries x
                       where x.tenant_id = e.tenant_id and x.payment_id = p.corrects_payment_id and x.bucket = 'pay_later' offset 0) o on true
    where e.tenant_id = p_tenant_id and e.bucket = 'pay_later' and e.entry_kind <> 'transfer_in'
      and e.customer_id = any (app.customer_family_ids(p_tenant_id, v_root))
    -- A correction never comes before what it corrects, whichever save began first. Saved at the same instant: orders and
    -- their corrections before money, and by their number, so the answer is always the same.
    order by greatest(e.created_at, o.created_at),
             case when e.entry_kind = 'charge' then 1 when o.entry_kind = 'charge' then 2 when e.entry_kind = 'transfer_out' then 6
                  when o.id is null then 3 when e.entry_kind = 'correction_plus' then 5 else 4 end,
             (select j.job_number from public.jobs j where j.tenant_id = e.tenant_id and j.id = e.job_id), e.id
  loop
    v_left := v_row.amount;
    -- An entry on an account that was merged a moment before, by a save that began first, belongs to the other account.
    v_wallet := coalesce(v_went[array_position(v_gone, v_row.wallet_id)], v_row.wallet_id);
    if v_row.kind = 'transfer_out' then
      v_wallet := coalesce(v_went[array_position(v_gone, v_row.other_wallet_id)], v_row.other_wallet_id);
      v_wallets := array_replace(v_wallets, v_row.wallet_id, v_wallet);
      v_part_at := array_replace(v_part_at, v_row.wallet_id, v_wallet);
      v_went := array_replace(v_went, v_row.wallet_id, v_wallet) || v_wallet;
      v_gone := v_gone || v_row.wallet_id;
      v_left := 0;
    elsif v_row.kind = 'charge' then
      v_lines := v_lines || v_row.id;
      v_wallets := v_wallets || v_wallet;
      v_unpaid := v_unpaid || v_row.amount;
      v_left := 0;
    elsif v_row.target_kind = 'charge' then
      v_line := array_position(v_lines, v_row.target_id);
      v_take := least(v_left, v_unpaid[v_line]);
      v_unpaid[v_line] := v_unpaid[v_line] - v_take;
      v_left := v_left - v_take;
      -- Before this rule more could come off an order than was owed for it. What had paid it then counts for the others.
      for k in reverse cardinality(v_parts) .. 1 loop
        exit when v_left <= 0;
        continue when v_part_on[k] <> v_line or v_parts[k] <= 0;
        v_take := least(v_left, v_parts[k]);
        v_parts[k] := v_parts[k] - v_take;
        v_left := v_left - v_take;
        v_part_by := v_part_by || v_part_by[k];
        v_part_at := v_part_at || v_wallet;
        v_part_on := v_part_on || 0;
        v_part_off := v_part_off || v_part_off[k];
        v_parts := v_parts || v_take;
        v_free := v_free || cardinality(v_parts);
      end loop;
      -- And even more than the order itself: the account came down by it, so it paid for the others too.
    elsif v_row.kind = 'correction_plus' then
      -- Received money taken back: what had reached no order first, then the orders it paid, the newest first.
      for v_line in
        select x.i from unnest(v_part_by, v_part_at, v_part_on, v_part_off, v_parts) with ordinality x(by_id, at_id, on_line, is_off, amount, i)
        where x.amount > 0 and (x.by_id = v_row.target_id or x.at_id = v_wallet and not x.is_off)
        order by x.by_id = v_row.target_id desc, x.on_line = 0 desc, x.on_line desc, x.i desc
      loop
        exit when v_left <= 0;
        v_take := least(v_left, v_parts[v_line]);
        v_parts[v_line] := v_parts[v_line] - v_take;
        v_left := v_left - v_take;
        if v_part_on[v_line] > 0 then
          v_unpaid[v_part_on[v_line]] := v_unpaid[v_part_on[v_line]] + v_take;
          v_wallets[v_part_on[v_line]] := v_wallet;
        end if;
      end loop;
      v_left := 0;
    end if;
    if v_left > 0 then
      v_part_by := v_part_by || case when v_row.target_kind = 'charge' then v_row.id else coalesce(v_row.target_id, v_row.id) end;
      v_part_at := v_part_at || v_wallet;
      v_part_on := v_part_on || 0;
      v_part_off := v_part_off || (v_row.kind = 'write_off');
      v_parts := v_parts || v_left;
      v_free := v_free || cardinality(v_parts);
    end if;
    -- Whatever has no order yet goes to the oldest one owed on its account.
    foreach i in array v_free loop
      for k in 1 .. cardinality(v_lines) loop
        exit when v_parts[i] <= 0;
        continue when v_wallets[k] <> v_part_at[i] or v_unpaid[k] <= 0;
        v_take := least(v_parts[i], v_unpaid[k]);
        v_unpaid[k] := v_unpaid[k] - v_take;
        v_parts[i] := v_parts[i] - v_take;
        v_part_by := v_part_by || v_part_by[i];
        v_part_at := v_part_at || v_part_at[i];
        v_part_on := v_part_on || k;
        v_part_off := v_part_off || v_part_off[i];
        v_parts := v_parts || v_take;
      end loop;
      if v_parts[i] <= 0 then
        v_free := array_remove(v_free, i);
      end if;
    end loop;
  end loop;
  return query
    select x.place::integer, e.payment_id, e.job_id, e.branch_id, e.created_at,
           coalesce(a.settled, 0), coalesce(a.written_off, 0), x.unpaid
    from unnest(v_lines, v_unpaid) with ordinality x(id, unpaid, place)
    join public.wallet_entries e on e.tenant_id = p_tenant_id and e.id = x.id
    left join (select y.on_line, sum(y.amount) filter (where not y.is_off) as settled, sum(y.amount) filter (where y.is_off) as written_off
               from unnest(v_part_on, v_part_off, v_parts) y(on_line, is_off, amount) group by y.on_line) a on a.on_line = x.place
    order by x.place;
end;
$function$;
