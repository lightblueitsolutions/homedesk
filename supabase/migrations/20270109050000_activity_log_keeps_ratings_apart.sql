-- The activity log and what it may say (DL-6047, card TC-P22M13-15).
-- A rating is read by the people the company chose for it (the rating setting); the activity log says that one came in,
-- not how many stars or which words. Lines that were written before are shown to those same people only.
create or replace trigger ratings_activity after insert on public.ratings
  for each row execute function app.tg_activity_log('messaging.rating', 'comment,product_stars,driver_stars,service_stars,lowest_stars');
create policy activity_log_ratings on public.activity_log as restrictive for select to authenticated
  using (record_type <> 'ratings' or (select app.can_view_ratings()) or (select app.is_platform_user()));

-- Words and answers about a customer that the log still wrote out (DL-052: a log line says that a field changed, not
-- what it said).
create or replace trigger jobs_activity after insert or update on public.jobs
  for each row execute function app.tg_activity_log('jobs.job', 'needs_text,requested_window,defer_reason_text,defer_offer,verification_note,proof_note,cancel_reason_text,location_link,redo_reason');
create or replace trigger job_custom_values_activity after insert or update on public.job_custom_values
  for each row execute function app.tg_activity_log('jobs.custom_value', 'value_text,value_number,value_date,delete_reason');
create or replace trigger referrals_activity after insert or update on public.referrals
  for each row execute function app.tg_activity_log('loyalty.referral', 'cancel_reason');
create or replace trigger offline_conflicts_activity after update on public.offline_conflicts
  for each row execute function app.tg_activity_log('jobs.offline_conflict', 'overwritten_value,winning_value');
