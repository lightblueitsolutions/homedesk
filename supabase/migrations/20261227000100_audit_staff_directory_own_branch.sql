-- Audit SEC-07 (Ibrahim, answer 25 A; DL-5370, card TC-P17M1-06): staff see only the names of
-- people in their own branches. Before this, any signed-in staff member could list every name in
-- the company.
--
-- Who sees which names:
--   * a person whose role covers all branches (access.all_branches, the Owner included) sees the
--     whole company, as before;
--   * everyone else sees themselves, people they added, and people who work or worked in a branch
--     they can see (app.visible_branch_ids, which also covers the branches a branch manager
--     manages). People who worked there before stay named, so old orders still say who did what;
--   * the managers of those branches (or of their parent branch), now or before, and company-wide people (the
--     Owner and roles covering all branches), because they act on those branches' orders.
-- The name lookups inside the job sheet, board, leads, uploads and complaints reads go through this
-- same function, so they follow the same rule without being redefined.

create or replace function public.staff_directory()
returns table (id uuid, full_name text, role_id uuid)
language plpgsql stable security definer
set search_path = ''
as $$
#variable_conflict use_column
declare
  v_tenant   uuid := app.current_tenant_id();
  v_me       uuid;
  v_branches uuid[];
begin
  if v_tenant is null then
    return;
  end if;
  if app.has_permission('access.all_branches') then
    return query
      select sp.id, sp.full_name, sp.role_id
      from public.staff_profiles sp
      where sp.tenant_id = v_tenant
      order by sp.full_name;
    return;
  end if;
  v_me := app.current_staff_id();
  v_branches := app.visible_branch_ids();
  return query
    select sp.id, sp.full_name, sp.role_id
    from public.staff_profiles sp
    where sp.tenant_id = v_tenant
      and (sp.id = v_me
           or sp.created_by = v_me
           or sp.id in (select sb.staff_id from public.staff_branches sb
                        where sb.tenant_id = v_tenant and sb.branch_id = any (v_branches))
           or sp.id in (select bm.staff_id from public.branch_managers bm
                        where bm.tenant_id = v_tenant
                          and (bm.branch_id = any (v_branches)
                               or bm.branch_id in (select b.parent_branch_id from public.branches b
                                                   where b.tenant_id = v_tenant and b.id = any (v_branches))))
           or sp.role_id in (select r.id from public.roles r
                             where r.tenant_id = v_tenant
                               and (r.base_key = 'owner'
                                    or exists (select 1 from public.role_permissions rp
                                               where rp.tenant_id = v_tenant and rp.role_id = r.id
                                                 and rp.permission_key = 'access.all_branches' and rp.is_granted))))
    order by sp.full_name;
end;
$$;

comment on function public.staff_directory() is
  'Names and roles of the staff the signed-in person may see: the whole company with "All branches", otherwise people of the branches they can see, those branches'' managers and company-wide people (audit SEC-07, DL-5370). No phone numbers, emails or account status.';

revoke execute on function public.staff_directory() from public, anon;
grant execute on function public.staff_directory() to authenticated, service_role;

-- Who has read an announcement: the same rule for names. Copied from
-- 20261130300000_p3_announcements.sql (its only definition); only the name filter and "others" are new.
create or replace function public.announcements_readers(p_announcement_id uuid) returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_a public.announcements;
begin
  select * into v_a from public.announcements a where a.id = p_announcement_id and a.tenant_id = app.current_tenant_id();
  if v_a.id is null or not app.ann_may_follow(v_a.created_by) then
    return null;
  end if;
  return jsonb_build_object(
    'id', v_a.id, 'title', v_a.title, 'must_acknowledge', v_a.must_acknowledge,
    'readers', coalesce((
      select jsonb_agg(jsonb_build_object('name', sp.full_name, 'read_at', rd.created_at,
                                          'is_acknowledged', coalesce(rd.is_acknowledged, false))
                       order by (rd.id is null), sp.full_name, sp.id)
      from app.ann_recipients(v_a.tenant_id, v_a.branch_ids, v_a.role_ids) r
      join public.staff_profiles sp on sp.tenant_id = v_a.tenant_id and sp.id = r.staff_id
      left join public.announcement_reads rd
        on rd.tenant_id = v_a.tenant_id and rd.announcement_id = v_a.id and rd.staff_id = sp.id
      where sp.id is distinct from v_a.created_by
        and sp.id in (select d.id from public.staff_directory() d)), '[]'::jsonb),
    -- People of other branches are counted, not named (audit SEC-07, DL-5370).
    'others', (
      select count(*)
      from app.ann_recipients(v_a.tenant_id, v_a.branch_ids, v_a.role_ids) r
      where r.staff_id is distinct from v_a.created_by
        and r.staff_id not in (select d.id from public.staff_directory() d)));
end;
$$;
