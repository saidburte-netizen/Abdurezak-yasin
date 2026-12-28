-- Alfiya Bread and Cake House
-- Record a successful user login in the audit log.
-- Called by the app right after a sign in succeeds. Security definer so
-- it can write the audit row even though clients cannot call log_audit.

create or replace function public.log_login()
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null then
    raise exception 'You must be signed in to record a login.' using errcode = '42501';
  end if;

  if not exists (
    select 1 from public.profiles where id = v_uid and is_active
  ) then
    raise exception 'Your account is not active.' using errcode = '42501';
  end if;

  perform public.log_audit(
    'login',
    'auth',
    v_uid::text,
    jsonb_build_object('at', now())
  );
end;
$$;

revoke all on function public.log_login() from public, anon;
grant execute on function public.log_login() to authenticated, service_role;
