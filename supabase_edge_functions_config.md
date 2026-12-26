# Supabase CLI Configuration for CCTF Philippines Backend
# Public endpoints allow anonymous citizen invocations (with validation + spam checks inside code).
# Admin-only endpoints enforce Supabase JWT verification at the gateway AND check public.app_admins.

project_id = "cctf-philippines"

[functions.submit-feedback]
verify_jwt = false

[functions.manage-subscribers]
verify_jwt = false

[functions.notify-subscribers]
verify_jwt = true

[functions.manage-users]
verify_jwt = true
