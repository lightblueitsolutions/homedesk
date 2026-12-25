-- Seed: earnings module. Tier C (seed script). Safe to run more than once: fixed ids, "on conflict do nothing".
-- One paused demo rule with a long name and a few incentive lines on the demo order PD-900002, so the
-- rules, incentive lines and My earnings screens have real rows (long names, large amounts, every
-- status) in the browser width checks. The rule is paused, so it makes no lines of its own; its
-- lines here are loaded directly.
-- Standard 6.1 §14 (DL-3662): the whole file runs in one transaction; an error leaves nothing half-loaded.
begin;

insert into public.incentive_rules (id, tenant_id, rule_name, workspace_ids, basis, flat_amount, active_from, is_active,
                                    first_used_at, created_by)
values ('d1e90000-0000-4000-8000-000000000001', 'd1000000-0000-4000-8000-000000000000',
        'Home delivery and sample collection incentive, whole delivery team',
        array['d1a00000-0000-4000-8000-000000000001']::uuid[], 'flat_per_job', 1234567.50, app.tenant_today('d1000000-0000-4000-8000-000000000000') - 30, false,
        now(), 'd1c00000-0000-4000-8000-000000000001')
on conflict do nothing;

insert into public.incentive_lines (id, tenant_id, branch_id, workspace_id, job_id, rule_id, staff_id, line_kind, amount,
                                    status, earned_on, calc, decided_at, reject_reason, settled_at, settled_by, settle_note)
select v.id, 'd1000000-0000-4000-8000-000000000000', 'd1b00000-0000-4000-8000-000000000001',
       'd1a00000-0000-4000-8000-000000000001', 'd1e00000-0000-4000-8000-000000000002',
       'd1e90000-0000-4000-8000-000000000001', v.staff_id, v.kind, v.amount, v.status, app.tenant_today('d1000000-0000-4000-8000-000000000000'),
       jsonb_build_object('basis', 'flat_per_job', 'split', 'equal', 'share_percent', 50, 'reason', 'Demo line'),
       case when v.status <> 'pending_approval' then now() end, v.reason,
       case when v.status = 'settled' then now() end,
       case when v.status = 'settled' then 'd1c00000-0000-4000-8000-000000000004'::uuid end, v.note
from (values
  ('d1e91000-0000-4000-8000-000000000001'::uuid, 'd1c00000-0000-4000-8000-000000000006'::uuid, 'earning', 617283.75,
   'pending_approval', null, null),
  ('d1e91000-0000-4000-8000-000000000002'::uuid, 'd1c00000-0000-4000-8000-000000000006'::uuid, 'earning', 99999.99,
   'approved', null, null),
  ('d1e91000-0000-4000-8000-000000000003'::uuid, 'd1c00000-0000-4000-8000-000000000006'::uuid, 'correction', -1250.00,
   'rejected', 'Demo: a long reason to check that the line wraps on a small phone screen without scrolling sideways', null),
  ('d1e91000-0000-4000-8000-000000000004'::uuid, 'd1c00000-0000-4000-8000-000000000002'::uuid, 'earning', 617283.75,
   'settled', null, 'Paid with the November salary, demo note')
) v(id, staff_id, kind, amount, status, reason, note)
where exists (select 1 from public.jobs j where j.id = 'd1e00000-0000-4000-8000-000000000002')
on conflict do nothing;

commit;
