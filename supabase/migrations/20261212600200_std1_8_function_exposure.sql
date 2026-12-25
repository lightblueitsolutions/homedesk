-- Standard 6.1 §1.8 (DL-3640): nothing in the public schema can be run by a signed-out visitor.
-- public.rls_auto_enable() is a function the hosting platform adds to new projects (an event trigger
-- that switches row level security on for new tables). It is not HomeDesk's and nobody calls it, but
-- signed-out visitors could (Supabase security advisor WARN). It only exists on the hosted project.
do $$
begin
  if to_regprocedure('public.rls_auto_enable()') is not null then
    revoke execute on function public.rls_auto_enable() from public, anon, authenticated;
  end if;
end;
$$;
