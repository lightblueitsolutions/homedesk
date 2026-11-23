-- P1 acceptance fix (T12, DL-170, Tier C card TC-P1M5-20): names on the job sheet.
--
-- Found by the Phase 1 acceptance run: public.job_sheet read people's names straight from
-- staff_profiles, which a receptionist or field person may not read (row level security shows
-- them only their own profile). So for a receptionist the job's "Assigned" was blank and every
-- stage change made by someone else showed as "System".
--
-- Fix: the same function, unchanged except that both names now come from public.staff_directory()
-- (name and role of the company's own staff, already shown to every staff member, DL-154). No
-- other column or rule changes; the function stays security invoker, so every other row the sheet
-- shows is still filtered by the reader's own row level security.

create or replace function public.job_sheet(p_job_id uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  select jsonb_build_object(
    'job', to_jsonb(j) - 'tenant_id',
    'workspace', (select jsonb_build_object('id', w.id, 'name', w.display_name, 'type', w.workspace_type,
                                            'proof_of_delivery', w.proof_of_delivery, 'is_team_allowed', w.is_team_allowed,
                                            'is_lead_worker_used', w.is_lead_worker_used)
                  from public.workspaces w where w.tenant_id = j.tenant_id and w.id = j.workspace_id),
    'branch_name', (select b.name from public.branches b where b.tenant_id = j.tenant_id and b.id = j.branch_id),
    'customer', (select jsonb_build_object('id', c.id, 'name', c.name, 'mobile', c.mobile, 'status', c.status)
                 from public.customers c where c.tenant_id = j.tenant_id and c.id = j.customer_id),
    'address', (select jsonb_build_object('id', a.id, 'address_text', a.address_text, 'landmark', a.landmark,
                                          'pin_code', a.pin_code, 'map_link', a.map_link,
                                          'latitude', a.latitude, 'longitude', a.longitude)
                from public.customer_addresses a where a.tenant_id = j.tenant_id and a.id = j.address_id and a.erased_at is null),
    'stages', (select jsonb_agg(jsonb_build_object('id', s.id, 'name', s.name, 'tag', s.tag, 'colour', s.colour,
                                                   'sort_order', s.sort_order, 'is_hidden', s.is_hidden) order by s.sort_order)
               from public.workspace_stages s where s.tenant_id = j.tenant_id and s.workspace_id = j.workspace_id),
    'history', coalesce((select jsonb_agg(jsonb_build_object('event', h.event, 'from_stage_id', h.from_stage_id,
                                                              'to_stage_id', h.to_stage_id, 'reason', h.reason,
                                                              'reason_text', h.reason_text, 'at', h.created_at,
                                                              'by', (select sd.full_name from public.staff_directory() sd where sd.id = h.created_by))
                                           order by h.created_at, h.id)
                         from public.job_stage_history h where h.tenant_id = j.tenant_id and h.job_id = j.id), '[]'::jsonb),
    'team', coalesce((select jsonb_agg(jsonb_build_object('staff_id', a.staff_id, 'role', a.assignment_role,
                                                          'is_lead_worker', a.is_lead_worker,
                                                          'name', (select sd.full_name from public.staff_directory() sd where sd.id = a.staff_id))
                                       order by a.assignment_role, a.created_at)
                      from public.job_assignments a where a.tenant_id = j.tenant_id and a.job_id = j.id and a.removed_at is null), '[]'::jsonb),
    'fields', coalesce((select jsonb_agg(jsonb_build_object('id', f.id, 'label', f.label, 'type', f.field_type, 'options', f.options,
                                                            'required_before_stage_id', f.required_before_stage_id,
                                                            'value', (select coalesce(to_jsonb(v.value_text), to_jsonb(v.value_number),
                                                                                      to_jsonb(v.value_date), to_jsonb(v.value_bool),
                                                                                      to_jsonb(v.value_attachment_id))
                                                                      from public.job_custom_values v
                                                                      where v.tenant_id = j.tenant_id and v.job_id = j.id
                                                                        and v.field_id = f.id and v.deleted_at is null))
                                         order by f.sort_order, f.label)
                        from public.workspace_custom_fields f
                        where f.tenant_id = j.tenant_id and f.workspace_id = j.workspace_id and f.is_active
                          and ((select app.has_permission('jobs.view_queue')) or f.is_visible_to_field)), '[]'::jsonb),
    'files', coalesce((select jsonb_agg(jsonb_build_object('id', a.id, 'purpose', a.purpose, 'file_name', a.file_name,
                                                           'storage_path', a.storage_path, 'at', a.created_at) order by a.created_at)
                       from public.attachments a where a.tenant_id = j.tenant_id and a.job_id = j.id
                         and a.deleted_at is null and a.erased_at is null), '[]'::jsonb),
    'trip_jobs', coalesce((select jsonb_agg(jsonb_build_object('id', t.id, 'job_number', t.job_number) order by t.job_number)
                           from public.jobs t where t.tenant_id = j.tenant_id and t.trip_id = j.trip_id and t.id <> j.id), '[]'::jsonb),
    'completion_blockers', to_jsonb(app.job_completion_blockers(j.id)),
    'can_edit', app.jobs_can_edit(j)
  )
  from public.jobs j
  where j.tenant_id = (select app.current_tenant_id()) and j.id = p_job_id
$function$;

-- Grants are kept by create or replace; restated so a fresh database reads the same.
revoke execute on function public.job_sheet(uuid) from public, anon;
grant execute on function public.job_sheet(uuid) to authenticated, service_role;
