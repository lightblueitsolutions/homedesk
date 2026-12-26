-- Row rules on for the last six internal tables of the app schema (DL-5255). Nobody signed in has any right
-- on them, and only the product's own functions, which own the tables, use them; so nothing changes for
-- anybody. With the rules on and no policy, a right given by mistake later still shows no row.
alter table app.cash_handover_codes enable row level security;
alter table app.money_reminders_sent enable row level security;
alter table app.delay_alerts_sent enable row level security;
alter table app.delay_alerts_live enable row level security;
alter table app.p4_onboardings enable row level security;
alter table app.p4_storage_removals enable row level security;
