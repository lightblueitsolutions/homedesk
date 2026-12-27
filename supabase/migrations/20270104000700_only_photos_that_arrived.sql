-- A photo is recorded first and its picture sent afterwards. A record whose picture never came, or
-- came only in part, counted as the proof of delivery and as the verification photo, so an order could
-- be finished or approved without a picture (DL-6217). From now on only a picture that is there counts.
-- Orders that are finished or approved already stay as they are. No stored row is changed.

-- Is there a picture of this kind on the order, besides one given file?
create function app.job_photo_is_there(p_tenant uuid, p_job uuid, p_purpose text, p_besides uuid default null) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.attachments a
                 where a.tenant_id = p_tenant and a.job_id = p_job and a.purpose = p_purpose
                   and a.deleted_at is null and a.erased_at is null and a.id is distinct from p_besides
                   and app.order_upload_is_stored(a.storage_path, a.size_bytes))
$$;
revoke all on function app.job_photo_is_there(uuid, uuid, text, uuid) from public, anon, authenticated;

-- Swaps one piece of a function that other work also changes; stops when it is not there exactly once.
create function pg_temp.m8d_swap(p_function regprocedure, p_from text, p_to text) returns void language plpgsql as $$
declare
  v_def   text := pg_get_functiondef(p_function);
  v_found integer := (length(v_def) - length(replace(v_def, p_from, ''))) / length(p_from);
begin
  if v_found <> 1 then
    raise exception 'arrived photos: % has "%" % times, expected once', p_function, p_from, v_found;
  end if;
  execute replace(v_def, p_from, p_to);
end;
$$;

select pg_temp.m8d_swap('app.job_completion_blockers(uuid)',
  $f$if not exists (select 1 from public.attachments a
                   where a.tenant_id = v_job.tenant_id and a.job_id = v_job.id and a.purpose = 'proof_of_delivery'
                     and a.deleted_at is null and a.erased_at is null)$f$,
  $t$if not app.job_photo_is_there(v_job.tenant_id, v_job.id, 'proof_of_delivery')$t$);

select pg_temp.m8d_swap('public.decide_verification(uuid, boolean, text, text)',
  $f$if not exists (select 1 from public.attachments a
                   where a.tenant_id = v_job.tenant_id and a.job_id = v_job.id and a.purpose = 'verification_photo'
                     and a.deleted_at is null and a.erased_at is null) then$f$,
  $t$if not app.job_photo_is_there(v_job.tenant_id, v_job.id, 'verification_photo') then$t$);

-- What a finished step stands on stays until the picture that replaces it is there. A record without a
-- picture is nothing to stand on, so it may go.
select pg_temp.m8d_swap('app.remove_job_file(uuid, text)',
  $f$and not exists (select 1 from public.attachments a
                     where a.tenant_id = v_job.tenant_id and a.job_id = v_job.id and a.purpose = v_file.purpose and a.id <> v_file.id
                       and a.deleted_at is null and a.erased_at is null) then$f$,
  $t$and app.order_upload_is_stored(v_file.storage_path, v_file.size_bytes)
     and not app.job_photo_is_there(v_job.tenant_id, v_job.id, v_file.purpose, v_file.id) then$t$);

-- The screens are told which pictures are still on their way.
select pg_temp.m8d_swap('public.field_job(uuid)',
  $f$'mime_type', f.mime_type,$f$,
  $t$'mime_type', f.mime_type,
                                                           'has_arrived', app.order_upload_is_stored(f.storage_path, f.size_bytes),$t$);
select pg_temp.m8d_swap('public.job_extras(uuid, boolean)',
  $f$    'broken_files', coalesce($f$,
  $t$    'arriving_files', coalesce((select jsonb_agg(a.id order by a.created_at) from public.attachments a
                                where a.tenant_id = v_job.tenant_id and a.job_id = v_job.id and a.deleted_at is null and a.erased_at is null
                                  and a.purpose <> 'invoice_photo' and a.created_at > now() - interval '10 minutes'
                                  and not app.order_upload_is_stored(a.storage_path, a.size_bytes)), '[]'),
    'broken_files', coalesce($t$);

drop function pg_temp.m8d_swap(regprocedure, text, text);
