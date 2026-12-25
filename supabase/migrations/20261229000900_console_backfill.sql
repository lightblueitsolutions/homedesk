-- Product Admin Console, last part: the only migration of this set that changes existing rows.
-- It lands only after a backup is proven. Card TC-P24M12-03.
--  Every person who has no User ID yet gets one. Nothing else about them changes.
-- The value given here is thrown away: the trigger draws each number.
update public.staff_profiles set user_number = '10000000' where user_number is null;
alter table public.staff_profiles alter column user_number set not null;

--  Every payment recorded before terms existed gives its company the term it paid for. A company with
--  no payment gets no term: its start date is not known, and nothing is made up. (Live on 26 Dec 2026:
--  no payments, so no terms.) Payments are never edited, so old ones keep an empty term link.
do $$
declare r record;
begin
  for r in select p.tenant_id, p.period_from, p.period_to from public.subscription_payments p
           where p.entry_kind = 'payment' and p.term_id is null
             and not exists (select 1 from public.subscription_payments x where x.reverses_payment_id = p.id)
           order by p.tenant_id, p.period_from loop
    perform app.term_for_period(r.tenant_id, r.period_from, r.period_to);
  end loop;
end;
$$;
