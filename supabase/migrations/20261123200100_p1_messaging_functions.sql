-- P1 messaging 2/2: wa.me messages, rating links, the public rating page, the Google review
-- prompt, rating settings, and web push delivery (Phase 1 section 11; Ibrahim's requirement 5).
-- Tier C (permissions, customer contact details leaving HomeDesk in a message, compliance).
--
-- Every change goes through ONE server-only door, public.messaging_action (same design as
-- jobs_action, DL-074): the HomeDesk server passes the person's live session and the visitor's
-- verified internet address, so the activity log keeps the real address. The public rating page
-- has its own two server-only functions (no one is signed in there). Errors carry a short key in
-- HINT that the screen turns into words from the language file.

-- ---------------------------------------------------------------------------
-- Small shared pieces
-- ---------------------------------------------------------------------------

-- {amount due}: the balance still due on the job's bill (the trip's bill when it is in a trip),
-- from the money module's own totals (P1-M4, app.money_bill_totals), as display text in the
-- company's currency: Indian rupees as "₹1,25,000.50", any other currency as "USD 12,345.00".
-- Blank while the bill has no amount yet (no invoice rows and no delivery fee), so the screen
-- lists it as a blank part. Never below zero (an overpaid bill shows 0.00).
create or replace function app.message_amount_due(p_job public.jobs) returns text
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_totals   record;
  v_currency text;
  v_amount   numeric;
begin
  select * into v_totals from app.money_bill_totals(p_job.tenant_id, app.money_bill_id(p_job));
  if coalesce(v_totals.grand_total_amount, 0) = 0 then
    return null;
  end if;
  select ts.currency_code into v_currency from public.tenant_settings ts where ts.tenant_id = p_job.tenant_id;
  v_amount := greatest(coalesce(v_totals.balance_due_amount, 0), 0);
  return case when coalesce(v_currency, 'INR') = 'INR'
              then '₹' || to_char(v_amount, 'FM9,99,99,99,99,990.00')
              else v_currency || ' ' || to_char(v_amount, 'FM999,999,999,990.00') end;
end;
$$;

comment on function app.message_amount_due(public.jobs) is
  'Balance due on the job''s bill as display text for the {amount due} placeholder; blank while the bill has no amount.';

-- May the signed-in person open a customer message for this job (section 7.4 "Messages: any staff
-- on the job")? Desk staff who see the customer's number in full, or people on the job itself when
-- the company shares the customer's number with field staff. The Owner always may.
create or replace function app.msg_can_message(p_job public.jobs) returns boolean
language sql stable security definer
set search_path = ''
as $$
  select coalesce(
    (select app.is_owner())
    or (app.permission_scope('customers.view') = 'full' and app.can_see_branch(p_job.branch_id)
        and app.has_permission('jobs.view_queue'))
    or (p_job.id = any (app.my_job_ids())
        and (select ts.is_contact_sharing_on from public.tenant_settings ts where ts.tenant_id = p_job.tenant_id)),
    false)
$$;

-- Does this rating earn the Google review prompt (section 11.3, company setting)?
create or replace function app.msg_rating_prompts_google(p_tenant_id uuid, p_lowest smallint) returns boolean
language sql stable security definer
set search_path = ''
as $$
  select coalesce(
    case (select ts.google_review_prompt_after from public.tenant_settings ts where ts.tenant_id = p_tenant_id)
      when 'any_rating' then p_lowest is not null
      else p_lowest = 5
    end, false)
$$;

-- The values of every placeholder of a job (section 5.7), except the two links, which only the
-- HomeDesk server can build (it knows the web address): {tracking link} and {rating link} are
-- left in the text for it to fill.
create or replace function app.msg_values(p_job public.jobs) returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_customer public.customers;
  v_branch   public.branches;
  v_settings public.tenant_settings;
  v_staff    text;
  v_driver   text;
  v_dphone   text;
  v_vehicle  text;
begin
  select * into v_customer from public.customers c where c.tenant_id = p_job.tenant_id and c.id = p_job.customer_id;
  select * into v_branch from public.branches b where b.tenant_id = p_job.tenant_id and b.id = p_job.branch_id;
  select * into v_settings from public.tenant_settings ts where ts.tenant_id = p_job.tenant_id;
  -- The person doing the job: the assigned staff member, else the person sending.
  select sp.full_name into v_staff from public.job_assignments a
  join public.staff_profiles sp on sp.tenant_id = a.tenant_id and sp.id = a.staff_id
  where a.tenant_id = p_job.tenant_id and a.job_id = p_job.id and a.assignment_role = 'assigned' and a.removed_at is null
  order by a.created_at limit 1;
  if v_staff is null then
    select sp.full_name into v_staff from public.staff_profiles sp
    where sp.tenant_id = p_job.tenant_id and sp.id = app.current_staff_id();
  end if;
  if p_job.driver_staff_id is not null then
    select sp.full_name, sp.mobile into v_driver, v_dphone from public.staff_profiles sp
    where sp.tenant_id = p_job.tenant_id and sp.id = p_job.driver_staff_id;
  elsif p_job.external_driver_id is not null then
    select d.name, d.phone, d.vehicle_number into v_driver, v_dphone, v_vehicle from public.external_drivers d
    where d.tenant_id = p_job.tenant_id and d.id = p_job.external_driver_id;
  end if;
  if p_job.vehicle_id is not null then
    select v.vehicle_number into v_vehicle from public.vehicles v where v.tenant_id = p_job.tenant_id and v.id = p_job.vehicle_id;
  end if;

  return jsonb_build_object(
    'customer name', coalesce(v_customer.name, ''),
    'customer label', coalesce(v_settings.customer_label_singular, ''),
    'job number', p_job.job_number,
    'workspace', (select w.display_name from public.workspaces w where w.tenant_id = p_job.tenant_id and w.id = p_job.workspace_id),
    'branch trade name', v_branch.trade_name,
    'branch phone', v_branch.phone,
    'google review link', coalesce(v_branch.google_review_link, ''),
    'amount due', coalesce(app.message_amount_due(p_job), ''),
    'staff name', coalesce(v_staff, ''),
    'driver name', coalesce(v_driver, ''),
    'driver phone', coalesce(v_dphone, ''),
    'vehicle number', coalesce(v_vehicle, ''),
    -- DL-131: the date and time the customer asked for (requested date, typed time window).
    'date', to_char(p_job.requested_on, 'DD Mon YYYY'),
    'time', coalesce(p_job.requested_window, ''));
end;
$$;

-- Fills a template's placeholders from msg_values; the link placeholders stay as they are.
-- Returns the text and the placeholders that came out empty (the screen warns about them).
create or replace function app.msg_fill(p_text text, p_values jsonb) returns jsonb
language plpgsql immutable
set search_path = ''
as $$
declare
  v_text  text := p_text;
  v_key   text;
  v_empty text[] := '{}';
begin
  for v_key in select jsonb_object_keys(p_values) loop
    if position('{' || v_key || '}' in v_text) > 0 then
      if coalesce(p_values ->> v_key, '') = '' then
        v_empty := v_empty || v_key;
      end if;
      v_text := replace(v_text, '{' || v_key || '}', coalesce(p_values ->> v_key, ''));
    end if;
  end loop;
  return jsonb_build_object('text', v_text, 'empty', to_jsonb(v_empty));
end;
$$;

-- The customer's WhatsApp number: the company's country code and the customer's mobile.
create or replace function app.msg_whatsapp_number(p_job public.jobs) returns text
language sql stable security definer
set search_path = ''
as $$
  select regexp_replace(app.tenant_phone_country_code(p_job.tenant_id), '[^0-9]', '', 'g') || c.mobile
  from public.customers c where c.tenant_id = p_job.tenant_id and c.id = p_job.customer_id and c.mobile is not null
$$;

-- Loads a job the caller may see and message.
create or replace function app.msg_load_job(p_job_id uuid) returns public.jobs
language plpgsql
set search_path = ''
as $$
declare
  v_job public.jobs;
begin
  perform app.jobs_caller();
  v_job := app.jobs_load(p_job_id);
  if not app.msg_can_message(v_job) then
    perform app.jobs_fail('not_allowed', 'You cannot message the customer of this job.', '42501');
  end if;
  if app.msg_whatsapp_number(v_job) is null then
    perform app.jobs_fail('no_mobile', 'This job has no customer mobile yet.');
  end if;
  return v_job;
end;
$$;

-- A new rating link for a completed job (section 11.2): valid 7 days, one submission, replacing
-- any earlier unused link. Returns the code once; only its hash is kept.
create or replace function app.msg_issue_rating_link(p_job public.jobs) returns text
language plpgsql
set search_path = ''
as $$
declare
  v_token text;
begin
  if not coalesce((select ts.is_rating_request_sent from public.tenant_settings ts where ts.tenant_id = p_job.tenant_id), false) then
    perform app.jobs_fail('ratings_off', 'Rating requests are switched off for this company.');
  end if;
  if p_job.completed_at is null then
    perform app.jobs_fail('rating_not_ready', 'A rating link can be sent once the job is Completed.');
  end if;
  if exists (select 1 from public.ratings r where r.tenant_id = p_job.tenant_id and r.job_id = p_job.id) then
    perform app.jobs_fail('already_rated', 'This customer has already rated this job.');
  end if;
  update public.rating_links set revoked_at = now()
  where tenant_id = p_job.tenant_id and job_id = p_job.id and used_at is null and revoked_at is null;
  -- 24 random bytes: a 32-character code.
  v_token := rtrim(translate(encode(extensions.gen_random_bytes(24), 'base64'), '+/', '-_'), '=');
  insert into public.rating_links (tenant_id, job_id, branch_id, token_hash, expires_at)
  values (p_job.tenant_id, p_job.id, p_job.branch_id, extensions.digest(v_token, 'sha256'), now() + interval '7 days');
  return v_token;
end;
$$;

create or replace function app.msg_log(p_job public.jobs, p_kind text, p_template public.message_templates) returns void
language sql
set search_path = ''
as $$
  insert into public.message_log (tenant_id, job_id, branch_id, kind, template_id, when_used, template_name, created_by)
  values (p_job.tenant_id, p_job.id, p_job.branch_id, p_kind, p_template.id, p_template.when_used, p_template.name,
          app.current_staff_id())
$$;

-- ---------------------------------------------------------------------------
-- Opening a message (section 11.1). Returns what the server needs to build the wa.me link:
--   { number, text, empty: [...], rating_token? }
-- ---------------------------------------------------------------------------

create or replace function app.msg_open_template(p_job_id uuid, p_template_id uuid) returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  v_job   public.jobs;
  v_tpl   public.message_templates;
  v_fill  jsonb;
  v_token text;
  v_track text;
begin
  v_job := app.msg_load_job(p_job_id);
  select * into v_tpl from public.message_templates t
  where t.tenant_id = v_job.tenant_id and t.id = p_template_id and t.workspace_id = v_job.workspace_id and t.is_active;
  if v_tpl.id is null then
    perform app.jobs_fail('template_not_found', 'This message is not available for this job.', 'P0002');
  end if;
  -- The Completed template carries the rating link: sending it makes a fresh one.
  if v_tpl.when_used = 'completed_rating' and position('{rating link}' in v_tpl.message_text) > 0 then
    v_token := app.msg_issue_rating_link(v_job);
  end if;
  -- A template with {tracking link} gets a fresh link from the field module, with its own checks
  -- (who may send it, order dispatched or started, no external driver); it replaces the earlier
  -- link (DL-081). The screen asks first when a link is still live.
  if position('{tracking link}' in v_tpl.message_text) > 0 then
    v_track := app.field_issue_tracking_link(v_job.id) ->> 'token';
  end if;
  v_fill := app.msg_fill(v_tpl.message_text, app.msg_values(v_job));
  perform app.msg_log(v_job, case when v_token is null then 'template' else 'rating_link' end, v_tpl);
  -- A rating-link message is logged as "rating_link" but still names its template.
  return v_fill || jsonb_build_object('number', app.msg_whatsapp_number(v_job), 'rating_token', v_token,
                                      'tracking_token', v_track, 'template_name', v_tpl.name);
end;
$$;

-- "Send rating link" (section 11.2): the workspace's Completed template, or a plain fallback text
-- (from the language file on the server) when the company has none switched on.
create or replace function app.msg_send_rating_link(p_job_id uuid) returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  v_job   public.jobs;
  v_tpl   public.message_templates;
  v_token text;
  v_fill  jsonb;
begin
  v_job := app.msg_load_job(p_job_id);
  v_token := app.msg_issue_rating_link(v_job);
  select * into v_tpl from public.message_templates t
  where t.tenant_id = v_job.tenant_id and t.workspace_id = v_job.workspace_id and t.when_used = 'completed_rating' and t.is_active;
  v_fill := case when v_tpl.id is null then jsonb_build_object('text', null, 'empty', '[]'::jsonb)
                 else app.msg_fill(v_tpl.message_text, app.msg_values(v_job)) end;
  insert into public.message_log (tenant_id, job_id, branch_id, kind, template_id, when_used, template_name, created_by)
  values (v_job.tenant_id, v_job.id, v_job.branch_id, 'rating_link', v_tpl.id, 'completed_rating', v_tpl.name, app.current_staff_id());
  return v_fill || jsonb_build_object('number', app.msg_whatsapp_number(v_job), 'rating_token', v_token,
                                      'customer_name', coalesce((select c.name from public.customers c
                                                                 where c.tenant_id = v_job.tenant_id and c.id = v_job.customer_id), ''),
                                      'trade_name', (select b.trade_name from public.branches b
                                                     where b.tenant_id = v_job.tenant_id and b.id = v_job.branch_id));
end;
$$;

-- The Google review prompt (section 11.3): only after a rating that earns it, and only when the
-- branch has a Google review link. The server writes the message text from the language file.
create or replace function app.msg_open_google_review(p_job_id uuid) returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  v_job    public.jobs;
  v_lowest smallint;
  v_link   text;
begin
  v_job := app.msg_load_job(p_job_id);
  select r.lowest_stars into v_lowest from public.ratings r where r.tenant_id = v_job.tenant_id and r.job_id = v_job.id;
  if not app.msg_rating_prompts_google(v_job.tenant_id, v_lowest) then
    perform app.jobs_fail('google_not_earned', 'The Google review prompt shows only after a qualifying rating.');
  end if;
  select b.google_review_link into v_link from public.branches b where b.tenant_id = v_job.tenant_id and b.id = v_job.branch_id;
  if v_link is null then
    perform app.jobs_fail('no_review_link', 'Add a Google review link in branch settings.');
  end if;
  insert into public.message_log (tenant_id, job_id, branch_id, kind, created_by)
  values (v_job.tenant_id, v_job.id, v_job.branch_id, 'google_review', app.current_staff_id());
  return jsonb_build_object('number', app.msg_whatsapp_number(v_job), 'link', v_link,
                            'customer_name', coalesce((select c.name from public.customers c
                                                       where c.tenant_id = v_job.tenant_id and c.id = v_job.customer_id), ''),
                            'trade_name', (select b.trade_name from public.branches b
                                           where b.tenant_id = v_job.tenant_id and b.id = v_job.branch_id));
end;
$$;

-- ---------------------------------------------------------------------------
-- Company settings for ratings (Owner only, like every company setting)
-- ---------------------------------------------------------------------------

create or replace function app.msg_save_settings(p jsonb) returns void
language plpgsql
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
  v_vis    text := p ->> 'rating_visibility';
  v_after  text := p ->> 'google_review_prompt_after';
  v_on     boolean;
  v_item   jsonb;
  v_staff  uuid;
begin
  perform app.jobs_caller();
  if not app.is_owner() then
    perform app.jobs_fail('not_allowed', 'Only the Owner can change the rating settings.', '42501');
  end if;
  begin
    v_on := (p ->> 'is_rating_request_sent')::boolean;
  exception when others then
    v_on := null;
  end;
  if v_on is null or v_vis not in ('by_role', 'by_named_users') or v_after not in ('five_stars', 'any_rating') then
    perform app.jobs_fail('value_invalid', 'A rating setting is not valid.', '22023');
  end if;
  update public.tenant_settings
  set is_rating_request_sent = v_on, rating_visibility = v_vis, google_review_prompt_after = v_after
  where tenant_id = v_tenant;

  -- Named people: a toggle per person; switched off rows stay (history), switched on rows are added.
  if jsonb_typeof(p -> 'viewers') = 'array' then
    for v_item in select * from jsonb_array_elements(p -> 'viewers') loop
      begin
        v_staff := (v_item ->> 'staff_id')::uuid;
      exception when others then
        perform app.jobs_fail('value_invalid', 'A person is not valid.', '22023');
      end;
      if not exists (select 1 from public.staff_profiles sp where sp.tenant_id = v_tenant and sp.id = v_staff) then
        perform app.jobs_fail('not_found', 'Person not found.', 'P0002');
      end if;
      insert into public.rating_viewers (tenant_id, staff_id, is_enabled)
      values (v_tenant, v_staff, coalesce((v_item ->> 'is_enabled')::boolean, false))
      on conflict (tenant_id, staff_id) do update set is_enabled = excluded.is_enabled
      where rating_viewers.is_enabled is distinct from excluded.is_enabled;
    end loop;
  end if;
end;
$$;

-- A branch's Google review link (section 11.3 "Add a Google review link in branch settings").
-- The Owner, or a Branch Manager of that branch.
create or replace function app.msg_set_review_link(p_branch_id uuid, p_link text) returns void
language plpgsql
set search_path = ''
as $$
declare
  v_link text := nullif(btrim(p_link), '');
begin
  perform app.jobs_caller();
  if not exists (select 1 from public.branches b where b.tenant_id = app.current_tenant_id() and b.id = p_branch_id) then
    perform app.jobs_fail('not_found', 'Branch not found.', 'P0002');
  end if;
  if not (app.is_owner() or app.manages_branch(p_branch_id)) then
    perform app.jobs_fail('not_allowed', 'Only the Owner or this branch''s manager can change its Google review link.', '42501');
  end if;
  if v_link is not null and (v_link !~ '^https://[^\s]+$' or char_length(v_link) > 500) then
    perform app.jobs_fail('review_link_invalid', 'The link must start with https:// and have no spaces.');
  end if;
  update public.branches set google_review_link = v_link
  where tenant_id = app.current_tenant_id() and id = p_branch_id;
end;
$$;

-- ---------------------------------------------------------------------------
-- The one server-only door for messaging changes
-- ---------------------------------------------------------------------------

create or replace function public.messaging_action(p_session_id uuid, p_ip inet, p_action text, p_args jsonb)
returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v     jsonb := coalesce(p_args, '{}'::jsonb);
  v_out jsonb;
  v_job uuid;
begin
  perform app.auth_act_as_session(p_session_id);
  perform app.auth_note_visitor_ip(p_ip);
  begin
    v_job := nullif(v ->> 'job_id', '')::uuid;
  exception when others then
    perform app.jobs_fail('value_invalid', 'Job not valid.', '22023');
  end;

  case p_action
    when 'open_template' then
      v_out := app.msg_open_template(v_job, (v ->> 'template_id')::uuid);
    when 'send_rating_link' then
      v_out := app.msg_send_rating_link(v_job);
    when 'open_google_review' then
      v_out := app.msg_open_google_review(v_job);
    when 'save_rating_settings' then
      perform app.msg_save_settings(v -> 'settings');
    when 'set_review_link' then
      perform app.msg_set_review_link((v ->> 'branch_id')::uuid, v ->> 'link');
    else
      perform app.jobs_fail('value_invalid', 'Unknown messaging action.', '22023');
  end case;
  return jsonb_build_object('ok', true, 'data', v_out);
end;
$$;

comment on function public.messaging_action(uuid, inet, text, jsonb) is
  'Server only: runs one messaging action as the person of a live session, logging the verified visitor address.';

-- ---------------------------------------------------------------------------
-- Reads for the job sheet and the ratings screen (run as the signed-in person)
-- ---------------------------------------------------------------------------

-- The Messages panel of one job: its templates, what was opened, the rating (when the person may
-- view ratings) and whether the Google prompt shows. Never the customer's number.
create or replace function public.messaging_job_panel(p_job_id uuid) returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_job     public.jobs;
  v_rating  public.ratings;
  v_link    public.rating_links;
  v_branch  public.branches;
  v_ratings_on boolean;
begin
  if app.current_staff_id() is null then
    return null;
  end if;
  select * into v_job from public.jobs j where j.id = p_job_id and j.tenant_id = app.current_tenant_id();
  if v_job.id is null or not app.can_see_job(v_job.branch_id, v_job.id) then
    return null;
  end if;
  select * into v_rating from public.ratings r where r.tenant_id = v_job.tenant_id and r.job_id = v_job.id;
  -- The link that counts: the live one when there is one, else the newest.
  select * into v_link from public.rating_links l where l.tenant_id = v_job.tenant_id and l.job_id = v_job.id
  order by l.revoked_at is not null, l.created_at desc, l.id limit 1;
  select * into v_branch from public.branches b where b.tenant_id = v_job.tenant_id and b.id = v_job.branch_id;
  select ts.is_rating_request_sent into v_ratings_on from public.tenant_settings ts where ts.tenant_id = v_job.tenant_id;

  return jsonb_build_object(
    'can_message', app.msg_can_message(v_job),
    'has_mobile', app.msg_whatsapp_number(v_job) is not null,
    'is_completed', v_job.completed_at is not null,
    'is_cancelled', v_job.cancelled_at is not null,
    'ratings_on', coalesce(v_ratings_on, false),
    'templates', coalesce((
      select jsonb_agg(jsonb_build_object('id', t.id, 'name', t.name, 'when_used', t.when_used)
                       order by case t.when_used when 'custom' then 1 else 0 end, t.name)
      from public.message_templates t
      where t.tenant_id = v_job.tenant_id and t.workspace_id = v_job.workspace_id and t.is_active), '[]'::jsonb),
    'log', coalesce((
      select jsonb_agg(jsonb_build_object('kind', x.kind, 'template_name', x.template_name, 'when_used', x.when_used,
                                          'by', x.full_name, 'at', x.created_at) order by x.created_at desc)
      from (select m.kind, m.template_name, m.when_used, m.created_at, sp.full_name
            from public.message_log m
            join public.staff_profiles sp on sp.tenant_id = m.tenant_id and sp.id = m.created_by
            where m.tenant_id = v_job.tenant_id and m.job_id = v_job.id
            order by m.created_at desc limit 50) x), '[]'::jsonb),
    'rating_link', case when v_link.id is null then null else jsonb_build_object(
      'sent_at', v_link.created_at, 'expires_at', v_link.expires_at,
      'state', case when v_link.used_at is not null then 'used'
                    when v_link.revoked_at is not null then 'replaced'
                    when v_link.expires_at <= now() then 'expired' else 'open' end) end,
    -- A tracking link the customer may still be using (DL-087: 12 hours): sending the tracking
    -- message again replaces it, so the screen asks first.
    'tracking_link_live', exists (select 1 from public.tracking_links l
                                  where l.tenant_id = v_job.tenant_id and l.job_id = v_job.id and l.revoked_at is null
                                    and l.created_at > now() - interval '12 hours'),
    'is_rated', v_rating.id is not null,
    'rating', case when v_rating.id is not null and app.can_view_ratings() then jsonb_build_object(
      'product', v_rating.product_stars, 'driver', v_rating.driver_stars, 'service', v_rating.service_stars,
      'lowest', v_rating.lowest_stars, 'comment', v_rating.comment, 'at', v_rating.created_at) end,
    'google_prompt', v_rating.id is not null and app.msg_rating_prompts_google(v_job.tenant_id, v_rating.lowest_stars),
    'has_review_link', v_branch.google_review_link is not null);
end;
$$;

-- ---------------------------------------------------------------------------
-- The public rating page (section 11.2). Server-only: the HomeDesk server calls these with the
-- code from the link. They show only the branch's trade name, the job date and the star rows,
-- never a name, number or address, and never anything of another company.
-- ---------------------------------------------------------------------------

create or replace function public.rating_page(p_token text) returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_link public.rating_links;
  v_job  public.jobs;
begin
  if p_token is null or p_token !~ '^[A-Za-z0-9_-]{20,64}$' then
    return jsonb_build_object('state', 'not_found');
  end if;
  select * into v_link from public.rating_links l where l.token_hash = extensions.digest(p_token, 'sha256');
  if v_link.id is null then
    return jsonb_build_object('state', 'not_found');
  end if;
  -- A newer link was sent: say so, rather than "not found" (review of PR 20, S1).
  if v_link.revoked_at is not null and v_link.used_at is null then
    return jsonb_build_object('state', 'replaced');
  end if;
  if v_link.used_at is not null then
    return jsonb_build_object('state', 'used');
  end if;
  if v_link.expires_at <= now() then
    return jsonb_build_object('state', 'expired');
  end if;
  select * into v_job from public.jobs j where j.tenant_id = v_link.tenant_id and j.id = v_link.job_id;
  return jsonb_build_object(
    'state', 'open',
    'trade_name', (select b.trade_name from public.branches b where b.tenant_id = v_link.tenant_id and b.id = v_link.branch_id),
    'job_date', (v_job.completed_at at time zone (select ts.time_zone from public.tenant_settings ts
                                                   where ts.tenant_id = v_link.tenant_id))::date,
    'workspace_type', (select w.workspace_type from public.workspaces w where w.tenant_id = v_job.tenant_id and w.id = v_job.workspace_id));
end;
$$;

create or replace function public.submit_rating(p_token text, p_product smallint, p_driver smallint,
                                                p_service smallint, p_comment text) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_link    public.rating_links;
  v_job     public.jobs;
  v_type    text;
  v_rating  public.ratings;
  v_comment text := nullif(btrim(p_comment), '');
  v_who     uuid;
  v_told    integer := 0;
begin
  if p_token is null or p_token !~ '^[A-Za-z0-9_-]{20,64}$' then
    return jsonb_build_object('state', 'not_found');
  end if;
  select * into v_link from public.rating_links l where l.token_hash = extensions.digest(p_token, 'sha256') for update;
  if v_link.id is null then
    return jsonb_build_object('state', 'not_found');
  end if;
  -- A newer link was sent: say so, rather than "not found" (review of PR 20, S1).
  if v_link.revoked_at is not null and v_link.used_at is null then
    return jsonb_build_object('state', 'replaced');
  end if;
  if v_link.used_at is not null then
    return jsonb_build_object('state', 'used');
  end if;
  if v_link.expires_at <= now() then
    return jsonb_build_object('state', 'expired');
  end if;
  select * into v_job from public.jobs j where j.tenant_id = v_link.tenant_id and j.id = v_link.job_id;
  select w.workspace_type into v_type from public.workspaces w where w.tenant_id = v_job.tenant_id and w.id = v_job.workspace_id;

  if v_comment is not null and char_length(v_comment) > 1000 then
    return jsonb_build_object('state', 'invalid');
  end if;
  if v_type = 'product_delivery' then
    if p_product is null or p_driver is null or p_product not between 1 and 5 or p_driver not between 1 and 5 then
      return jsonb_build_object('state', 'invalid');
    end if;
    p_service := null;
  else
    if p_service is null or p_service not between 1 and 5 then
      return jsonb_build_object('state', 'invalid');
    end if;
    p_product := null;
    p_driver := null;
  end if;

  update public.rating_links set used_at = now() where id = v_link.id;
  insert into public.ratings (tenant_id, job_id, branch_id, rating_link_id, workspace_type,
                              product_stars, driver_stars, service_stars, comment)
  values (v_link.tenant_id, v_link.job_id, v_link.branch_id, v_link.id, v_type, p_product, p_driver, p_service, v_comment)
  returning * into v_rating;

  -- Assumption 01-8: a 1 or 2 star rating alerts the branch's managers (the Owner when the branch
  -- has none). The alert carries no stars: under "Named people" a manager may not be allowed to
  -- see ratings (DL-134), so it only names the job (review of PR 20, B1).
  if v_rating.lowest_stars <= 2 then
    for v_who in
      select distinct bm.staff_id from public.branch_managers bm
      join public.branches b on b.tenant_id = bm.tenant_id and b.id = v_link.branch_id
      join public.staff_profiles sp on sp.tenant_id = bm.tenant_id and sp.id = bm.staff_id and sp.status = 'active'
      where bm.tenant_id = v_link.tenant_id and bm.is_active and (bm.branch_id = b.id or bm.branch_id = b.parent_branch_id)
    loop
      perform app.notify(v_link.tenant_id, v_who, 'messaging.low_rating',
                         jsonb_build_object('job_number', v_job.job_number),
                         'jobs', v_job.id, '/jobs/' || v_job.id);
      v_told := v_told + 1;
    end loop;
    if v_told = 0 then
      for v_who in
        select sp.id from public.staff_profiles sp
        join public.roles r on r.tenant_id = sp.tenant_id and r.id = sp.role_id and r.is_built_in and r.base_key = 'owner'
        where sp.tenant_id = v_link.tenant_id and sp.status = 'active'
      loop
        perform app.notify(v_link.tenant_id, v_who, 'messaging.low_rating',
                           jsonb_build_object('job_number', v_job.job_number),
                           'jobs', v_job.id, '/jobs/' || v_job.id);
      end loop;
    end if;
  end if;
  return jsonb_build_object('state', 'thanks');
end;
$$;

-- ---------------------------------------------------------------------------
-- Web push (section 11.4; Ibrahim's requirement 5). A push carries NO content: it only wakes the
-- device, which then asks HomeDesk (signed in) for its newest notification. So nothing about a
-- customer or job passes through the browser makers' push services.
-- ---------------------------------------------------------------------------

-- Events that also go out as a push (Phase 1 sections 4.7, 7.10, 8.5, 9.7, 11.4 "Bell + push"),
-- plus the pending lead (requirement 5). "New job in queue" and the rest stay bell-only.
create or replace function app.push_events() returns text[]
language sql immutable
set search_path = ''
as $$
  select array['access.account_locked', 'jobs.pending_lead_waiting', 'jobs.verification_needed',
               'jobs.job_assigned', 'jobs.job_dispatched', 'jobs.cancel_requested', 'jobs.job_cancelled',
               'money.cash_overdue', 'money.driver_cash_over_limit', 'messaging.low_rating']
$$;

-- A device of the signed-in person: adds it, or moves it to this person (a shared browser belongs
-- to whoever switched push on last), and switches it on or off.
create or replace function public.push_register(p_endpoint text, p_p256dh text, p_auth text, p_label text,
                                                p_enabled boolean default true) returns uuid
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
  v_staff  uuid := app.current_staff_id();
  v_id     uuid;
begin
  if v_tenant is null or v_staff is null then
    raise exception 'Sign in first.' using errcode = '42501', hint = 'not_signed_in';
  end if;
  if p_endpoint is null or p_endpoint !~ '^https://[^\s]+$' or char_length(p_endpoint) > 1000 then
    raise exception 'Not a push address.' using errcode = '22023', hint = 'value_invalid';
  end if;
  select id into v_id from public.push_subscriptions
  where endpoint = p_endpoint and tenant_id = v_tenant and staff_id = v_staff;
  if v_id is null then
    delete from public.push_subscriptions where endpoint = p_endpoint;
    insert into public.push_subscriptions (tenant_id, staff_id, endpoint, p256dh_key, auth_key, device_label, is_enabled)
    values (v_tenant, v_staff, p_endpoint, p_p256dh, p_auth, nullif(btrim(left(p_label, 120)), ''), coalesce(p_enabled, true))
    returning id into v_id;
  else
    update public.push_subscriptions
    set p256dh_key = p_p256dh, auth_key = p_auth, is_enabled = coalesce(p_enabled, true),
        device_label = coalesce(nullif(btrim(left(p_label, 120)), ''), device_label)
    where id = v_id;
  end if;
  return v_id;
end;
$$;

-- Server only: hands out the pushes now due (optionally for one company) and marks their
-- notifications as pushed, so each goes out once. Only notifications of the last 24 hours.
create or replace function public.push_take_due(p_tenant_id uuid default null, p_limit integer default 200)
returns table (notification_id uuid, subscription_id uuid, endpoint text)
language plpgsql volatile security definer
set search_path = ''
as $$
begin
  return query
  with due as (
    select n.id, n.tenant_id, n.recipient_staff_id from public.notifications n
    where n.pushed_at is null and n.created_at > now() - interval '24 hours'
      and (p_tenant_id is null or n.tenant_id = p_tenant_id)
      and n.event_key = any (app.push_events())
      and exists (select 1 from public.push_subscriptions s
                  where s.tenant_id = n.tenant_id and s.staff_id = n.recipient_staff_id and s.is_enabled)
    order by n.created_at
    limit greatest(1, least(coalesce(p_limit, 200), 1000))
    for update of n skip locked
  ), marked as (
    update public.notifications n set pushed_at = now() from due where n.id = due.id
    returning n.id, n.tenant_id, n.recipient_staff_id
  )
  select m.id, s.id, s.endpoint from marked m
  join public.push_subscriptions s on s.tenant_id = m.tenant_id and s.staff_id = m.recipient_staff_id and s.is_enabled;
end;
$$;

-- Server only: a device the push service says no longer exists is switched off.
create or replace function public.push_subscription_gone(p_subscription_id uuid) returns void
language sql volatile security definer
set search_path = ''
as $$
  update public.push_subscriptions set is_enabled = false where id = p_subscription_id
$$;

-- ---------------------------------------------------------------------------
-- Rights on functions
-- ---------------------------------------------------------------------------

revoke execute on function
  app.message_amount_due(public.jobs), app.msg_can_message(public.jobs), app.msg_rating_prompts_google(uuid, smallint),
  app.msg_values(public.jobs), app.msg_fill(text, jsonb), app.msg_whatsapp_number(public.jobs),
  app.msg_load_job(uuid), app.msg_issue_rating_link(public.jobs), app.msg_log(public.jobs, text, public.message_templates),
  app.msg_open_template(uuid, uuid), app.msg_send_rating_link(uuid), app.msg_open_google_review(uuid),
  app.msg_save_settings(jsonb), app.msg_set_review_link(uuid, text), app.push_events(),
  app.tg_rating_links_guard()
from public, anon, authenticated;

revoke execute on function
  public.messaging_action(uuid, inet, text, jsonb), public.messaging_job_panel(uuid),
  public.rating_page(text), public.submit_rating(text, smallint, smallint, smallint, text),
  public.push_register(text, text, text, text, boolean), public.push_take_due(uuid, integer),
  public.push_subscription_gone(uuid)
from public, anon, authenticated;

grant execute on function public.messaging_action(uuid, inet, text, jsonb) to service_role;
grant execute on function public.rating_page(text) to service_role;
grant execute on function public.submit_rating(text, smallint, smallint, smallint, text) to service_role;
grant execute on function public.push_take_due(uuid, integer) to service_role;
grant execute on function public.push_subscription_gone(uuid) to service_role;
grant execute on function public.messaging_job_panel(uuid) to authenticated, service_role;
grant execute on function public.push_register(text, text, text, text, boolean) to authenticated, service_role;
