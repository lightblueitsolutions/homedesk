-- An order holds five photos. A photo whose sending broke off (a lost connection, a phone that
-- switched off) kept its place for ever, so five of those left an order that took no photo any more
-- (DL-6216). Such a photo stops counting after ten minutes, and the order page and the phone are told
-- which photos never arrived. No stored row is changed.

-- Swaps one piece of a function that other work also changes; stops when it is not there exactly once.
create function pg_temp.m8b_swap(p_function regprocedure, p_from text, p_to text) returns void language plpgsql as $$
declare
  v_def   text := pg_get_functiondef(p_function);
  v_found integer := (length(v_def) - length(replace(v_def, p_from, ''))) / length(p_from);
begin
  if v_found <> 1 then
    raise exception 'order photos: % has "%" % times, expected once', p_function, p_from, v_found;
  end if;
  execute replace(v_def, p_from, p_to);
end;
$$;

-- Ten minutes: long enough for a photo that is still on its way over a weak line.
select pg_temp.m8b_swap('public.add_job_attachment(uuid, text, text, text, text, integer)',
  $f$and a.deleted_at is null) >= 5$f$,
  $t$and a.deleted_at is null
                                    and (a.created_at > now() - interval '10 minutes'
                                         or app.order_upload_is_stored(a.storage_path, a.size_bytes))) >= 5$t$);

select pg_temp.m8b_swap('public.job_extras(uuid, boolean)',
  $f$    'removable_files', coalesce($f$,
  $t$    'broken_files', coalesce((select jsonb_agg(a.id order by a.created_at) from public.attachments a
                              where a.tenant_id = v_job.tenant_id and a.job_id = v_job.id and a.deleted_at is null and a.erased_at is null
                                and a.purpose <> 'invoice_photo' and a.created_at <= now() - interval '10 minutes'
                                and not app.order_upload_is_stored(a.storage_path, a.size_bytes)), '[]'),
    'removable_files', coalesce($t$);

select pg_temp.m8b_swap('public.field_job(uuid)',
  $f$'mime_type', f.mime_type)$f$,
  $t$'mime_type', f.mime_type,
                                                           'is_lost', f.created_at <= now() - interval '10 minutes'
                                                             and not app.order_upload_is_stored(f.storage_path, f.size_bytes))$t$);
