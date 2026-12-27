-- The reports about points, offers and campaigns have one form: asked for with its type of location (DL-5860).
-- The form without a type stood next to it for the pages that were still open or running when the new one went live
-- (DL-5854). Nothing asks for it any more. No stored row changes.
drop function public.report_points(date, date, uuid);
drop function public.report_vouchers(date, date, uuid);
drop function public.report_campaigns(date, date, uuid);

-- As in 20270101910800_m5_loyalty_reports.sql, without the star that only the old form used.
create or replace function app.report_payload_ids(p_key text, p_branch_id uuid, p_type_label text) returns uuid[]
language sql
stable
security definer
set search_path = ''
as $$
  select case when not app.report_may_open(p_key) then null
    else array(select x::uuid from jsonb_array_elements_text(app.report_filters(p_key, jsonb_build_object('branch_id', p_branch_id, 'type_label', p_type_label)) -> 'branch_ids') x) end
$$;
revoke all on function app.report_payload_ids(text, uuid, text) from public, anon, authenticated, service_role;
