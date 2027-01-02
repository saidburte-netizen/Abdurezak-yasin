-- Add the sales person role.
-- A sales person signs in with an email and password made by the admin.
-- The sales person can use only the outdoor interface and read receipts.
-- Run this file before 20270102000002_sales_person_access.sql.

alter type public.user_role add value if not exists 'sales_person';
