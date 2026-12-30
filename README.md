# CCTF Philippines Portal

Public information portal and admin CMS of the **Climate Change Task Force (CCTF) Philippines**. Visitors read news, regional and special command activities, the org chart and official issuances, and can send feedback or subscribe to alerts. Admins manage that content from a dashboard in the same page.

**Site admins:** see the illustrated, non-technical admin manual (Tagalog/English), [`docs/CCTF_Admin_Manual.pdf`](docs/CCTF_Admin_Manual.pdf).

## Features

| Public | Admin dashboard |
| --- | --- |
| National News, Regional, and Special Commands pages | Create, edit, draft and delete posts, with cover photos |
| Org Structure: 6-tier view and reporting tree | Manage regions and special commands, synced to the org chart |
| Issuances table with office filter and sorting | Manage officers, reporting lines, staff and portraits |
| Searchable Archive with combined filters | Create, edit and delete issuances |
| Feedback form | Review, resolve and delete feedback |
| Email alert sign-up | View and unsubscribe subscribers |
| Mobile layout | Manage accounts and admin roles (super admins only) |

## Tech stack

- **Frontend:** one static file, `index.html` (vanilla JavaScript). Tailwind CSS and `supabase-js` load from a CDN. There is no build step.
- **Backend:** Supabase (PostgreSQL with Row-Level Security, Auth, Storage, Deno Edge Functions).
- **Email (optional):** Resend, or Brevo if no Resend key is set.

## Project structure

```text
index.html                               The whole site: markup, styles, logic, admin CMS
Copy of REVISED ORG CHART 2.4.png        Official seal, used as the default logo (do not rename)
docs/CCTF_Admin_Manual.pdf               Manual for non-technical admins
supabase/config.toml                     Supabase CLI config
supabase/functions/manage-users/         Edge Function: accounts and admin roles
supabase/clear_sample_content.sql        One-time removal of the seeded demo rows
feedback_submission_edge_function.ts     Source of the submit-feedback function
subscriber_management_edge_function.ts   Source of the manage-subscribers function
admin_subscriber_alert_broadcaster.ts    Source of the notify-subscribers function
supabase_edge_functions_config.md        JWT settings for each function
```

## Run locally

Use any static web server from the project folder:

```bash
npx serve .
# or
python -m http.server 8000
```

Open the URL it prints (port 8000 for Python). An internet connection is required.

> The Supabase project URL in `index.html` is the configured project. Anything you change while signed in locally changes that project's data.

## Set up a new Supabase project

Skip this section if you are using the existing project.

### 1. Database and storage

The schema file is no longer in the working tree, but it is in git history. Extract it (in Git Bash):

```bash
git show 8e68369:cctf_philippines_supabase_schema_seed.sql > schema_seed.sql
```

Run it in **Supabase Dashboard > SQL Editor**. It creates the tables, security policies and storage buckets, and adds demo data. To remove the demo posts, regions, commands and org chart entries, review and run `supabase/clear_sample_content.sql`. It does not remove seeded rows in other tables, such as issuances.

This is the original schema. If the live database was changed later in the dashboard, those changes are not in this file.

Main tables: `app_admins`, `posts`, `regions`, `special_commands`, `org_nodes`, `org_staff`, `issuances`, `feedback_submissions`, `subscribers`.

### 2. First admin

Create the user in **Authentication > Users**, then run:

```sql
INSERT INTO public.app_admins (user_id, email, role)
SELECT id, email, 'super_admin' FROM auth.users WHERE email = 'admin@example.com';
```

Later accounts can be created from the dashboard's **Users** tab.

### 3. Connect the frontend

Change the fallback values of `SUPABASE_URL` and `SUPABASE_ANON` near the top of the script in `index.html`, or define these before that script runs:

```html
<script>
  window.__SUPABASE_URL__ = 'https://YOUR_PROJECT.supabase.co';
  window.__SUPABASE_ANON__ = 'YOUR_PUBLISHABLE_KEY';
</script>
```

The publishable (anon) key is meant to be public. **Never put the service role key in `index.html`.** The page does not read `.env` files.

### 4. Edge Functions

The Supabase CLI deploys from `supabase/functions/<name>/index.ts`, so copy the three root files into place first:

```bash
mkdir -p supabase/functions/{submit-feedback,manage-subscribers,notify-subscribers}
cp feedback_submission_edge_function.ts   supabase/functions/submit-feedback/index.ts
cp subscriber_management_edge_function.ts supabase/functions/manage-subscribers/index.ts
cp admin_subscriber_alert_broadcaster.ts  supabase/functions/notify-subscribers/index.ts
```

In `supabase/config.toml`, set `project_id` to your project ref and add:

```toml
[functions.submit-feedback]
verify_jwt = false

[functions.manage-subscribers]
verify_jwt = false

[functions.notify-subscribers]
verify_jwt = true
```

Keep the existing `manage-users` entry at `verify_jwt = true`. Then deploy:

```bash
supabase login
supabase link --project-ref YOUR_PROJECT_REF
supabase functions deploy
```

### 5. Function secrets

Set these with `supabase secrets set NAME=value`. Supabase supplies `SUPABASE_URL`, `SUPABASE_ANON_KEY` and `SUPABASE_SERVICE_ROLE_KEY` automatically.

| Secret | Purpose |
| --- | --- |
| `RESEND_API_KEY` or `BREVO_API_KEY` | Sends email. Without either, feedback and subscriptions are saved but no email is sent. |
| `EMAIL_FROM` | Sender, for example `CCTF Philippines <alerts@yourdomain>` |
| `ADMIN_FEEDBACK_EMAIL` | Inbox that receives feedback |
| `ALLOWED_ORIGIN` | Allowed site origins, comma-separated. Defaults to `*`. Not used by `manage-users`. |
| `SITE_PUBLIC_URL` | Public site address used in links |
| `TURNSTILE_SECRET_KEY` | Leave unset. The feedback form has no Turnstile widget yet, so setting it rejects every submission. |

## Deploy the site

Upload `index.html` and `Copy of REVISED ORG CHART 2.4.png` to the same folder on any static host. Do not publish the whole repository folder.

## Roles

| Role | Access |
| --- | --- |
| `editor` | All content, branding, feedback and subscribers |
| `super_admin` | Everything above, plus the Users tab |

The `manage-users` function enforces this on the server. Redeploy it whenever `supabase/functions/manage-users/index.ts` changes:

```bash
supabase functions deploy manage-users
```

## Features on hold

**Document attachments** (upload, edit and view on posts and issuances) are built but hidden, pending client approval. To turn them on, set `ATTACHMENTS_ENABLED` to `true` in `index.html`. While hidden, downloading an issuance gives a text summary. Cover photos are not affected.

## Known limitations

1. **Subscriber alerts are not sent.** The "Queue alert notification" checkbox only changes the confirmation message. The page never calls `notify-subscribers`.
2. **Feedback and subscriptions work without their Edge Functions, but with less protection.** If `submit-feedback` or `manage-subscribers` is not deployed, the page inserts directly into the database, as the security policies allow. No email is sent and there is no server-side rate limit.
3. **Someone who unsubscribed cannot re-subscribe** unless `manage-subscribers` is deployed.
4. **Replaced files stay in Storage.** Removing or replacing a photo or document updates the page but does not delete the old file.
5. **Feedback shows the latest 1,000 entries** in the dashboard.

## Troubleshooting

| Problem | Check |
| --- | --- |
| Signed in but the dashboard does not open | The account needs a row in `app_admins` |
| Users tab reports that `manage-users` cannot be reached | Deploy the function and check the project URL |
| Feedback says "NOT sent" | The database is reachable and the `feedback_public_insert_fallback` policy exists |
| Users tab reports "Unsupported action" | The deployed `manage-users` function is outdated; redeploy it |
| Photo or document upload fails | The `post-media`, `issuances`, `org-photos` and `site-branding` buckets and their policies exist |
| "Page could not render" | Click **Clear Cache & Reload** |
