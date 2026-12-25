-- Android driver app (PR 218, DL-4213): the nightly trail clean-up job, scheduled in
-- 20261213900000_driver_app_location.sql, is watched like every other HomeDesk job (job health,
-- 20261226000000, DL-5212). It runs once a day at 02:20 UTC, so it is late after 26 hours.
insert into app.job_expectations (job, max_gap) values ('homedesk-driver-trail-cleanup', '26 hours')
on conflict (job) do update set max_gap = excluded.max_gap;
