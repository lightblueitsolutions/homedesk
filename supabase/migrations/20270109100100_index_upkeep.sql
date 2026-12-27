-- Four links to another table had no index, and two tables kept the same index twice (DL-5861). No row changes.
create index p4_onboardings_tenant_idx on app.p4_onboardings (tenant_id);
create index role_two_factor_tenant_idx on app_auth.role_two_factor (tenant_id);
create index staff_two_factor_tenant_idx on app_auth.staff_two_factor (tenant_id);
create index reports_parent_key_idx on app.reports (parent_key);

-- Taking an index away waits for whoever uses the table, and everybody after waits behind it. Better to stop and try again.
set local lock_timeout = '5s';
-- The same columns, order and condition as jobs_pending_idx (20261123000000).
drop index public.jobs_waiting_leads_idx;
-- The same columns as the unique index incentive_rule_tiers_tenant_id_rule_id_sort_order_key.
drop index public.incentive_rule_tiers_rule_idx;
