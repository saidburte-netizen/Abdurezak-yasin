-- Alfiya Bread and Cake House
-- Security hardening: clients may no longer call log_audit directly.
-- Only the database owner and service_role (and the security definer
-- functions that use it internally) can write audit rows through it.
-- App users still write their own audit rows through the RLS-protected
-- audit_log table when a policy allows it.

revoke execute on function public.log_audit(text, text, text, jsonb) from authenticated;
