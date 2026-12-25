-- Seed: jobs module. Tier C (seed script). Safe to run more than once: fixed ids, "on conflict do nothing".
-- Two demo requests for Demo Healthcare so the workspace home and the job sheet have something to
-- show in the browser checks: one pending lead and one confirmed order. Numbers in the 900000 range
-- so they never meet the numbers the app gives out.
-- Standard 6.1 §14 (DL-3662): the whole file runs in one transaction; an error leaves nothing half-loaded.
begin;

insert into public.jobs (id, tenant_id, branch_id, workspace_id, job_number, customer_id, address_id,
                         is_at_customer_home, order_source, requested_on, needs_text, is_pending_lead, stage_id,
                         first_entry_by, created_by)
values
  ('d1e00000-0000-4000-8000-000000000001', 'd1000000-0000-4000-8000-000000000000',
   'd1b00000-0000-4000-8000-000000000001', 'd1a00000-0000-4000-8000-000000000001', 'PD-900001',
   'd1d00000-0000-4000-8000-000000000001', 'd1d10000-0000-4000-8000-000000000001',
   true, 'phone', app.tenant_today('d1000000-0000-4000-8000-000000000000'), 'Monthly medicines, same as last time.', true, null,
   'd1c00000-0000-4000-8000-000000000003', 'd1c00000-0000-4000-8000-000000000003'),
  ('d1e00000-0000-4000-8000-000000000002', 'd1000000-0000-4000-8000-000000000000',
   'd1b00000-0000-4000-8000-000000000001', 'd1a00000-0000-4000-8000-000000000001', 'PD-900002',
   'd1d00000-0000-4000-8000-000000000001', 'd1d10000-0000-4000-8000-000000000001',
   true, 'walk_in', app.tenant_today('d1000000-0000-4000-8000-000000000000'), 'Vitamin D drops.', false,
   (select s.id from public.workspace_stages s
    where s.tenant_id = 'd1000000-0000-4000-8000-000000000000'
      and s.workspace_id = 'd1a00000-0000-4000-8000-000000000001' and s.tag = 'new'),
   'd1c00000-0000-4000-8000-000000000003', 'd1c00000-0000-4000-8000-000000000003')
on conflict do nothing;

insert into public.job_stage_history (id, tenant_id, job_id, branch_id, event, to_stage_id, created_by)
select v.id, 'd1000000-0000-4000-8000-000000000000', v.job_id, 'd1b00000-0000-4000-8000-000000000001', v.event, j.stage_id,
       'd1c00000-0000-4000-8000-000000000003'
from (values ('d1e10000-0000-4000-8000-000000000001'::uuid, 'd1e00000-0000-4000-8000-000000000001'::uuid, 'pending_entered'),
             ('d1e10000-0000-4000-8000-000000000002'::uuid, 'd1e00000-0000-4000-8000-000000000002'::uuid, 'entered')) v(id, job_id, event)
join public.jobs j on j.id = v.job_id
on conflict do nothing;

commit;
