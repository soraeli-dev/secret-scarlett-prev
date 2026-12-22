-- ============================================================================
-- CLIMATE CHANGE TASK FORCE (CCTF) PHILIPPINES
-- Complete Production PostgreSQL Schema, RLS Policies, Storage & Seed Data
-- Target Platform: Supabase (PostgreSQL 15+)
--
-- HOW TO RUN:
--   1. Open your Supabase project dashboard -> SQL Editor -> New Query.
--   2. Paste this entire file and click "Run".
--   3. Safe to re-run: all DDL uses IF NOT EXISTS / DROP POLICY IF EXISTS,
--      and all seed inserts use ON CONFLICT (...) DO NOTHING.
-- ============================================================================

-- Ensure pgcrypto is enabled for gen_random_uuid()
CREATE EXTENSION IF NOT EXISTS pgcrypto;

-- ============================================================================
-- 1. UTILITY FUNCTIONS (updated_at + Admin Role Check)
-- ============================================================================

-- Automatically updates updated_at timestamp on row modifications
CREATE OR REPLACE FUNCTION public.handle_updated_at()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
  NEW.updated_at := now();
  RETURN NEW;
END;
$$;

-- Admin allowlist table (managed strictly via Supabase SQL Editor / Dashboard)
CREATE TABLE IF NOT EXISTS public.app_admins (
  user_id uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  email text NOT NULL UNIQUE,
  role text NOT NULL DEFAULT 'super_admin' CHECK (role IN ('super_admin', 'editor')),
  created_at timestamptz NOT NULL DEFAULT now()
);

-- SECURITY DEFINER helper used by all RLS policies and frontend RPC checks
CREATE OR REPLACE FUNCTION public.is_cctf_admin()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.app_admins
    WHERE user_id = auth.uid()
  );
$$;

GRANT EXECUTE ON FUNCTION public.is_cctf_admin() TO anon, authenticated;

-- ============================================================================
-- 2. CORE TABLES
-- ============================================================================

-- Singleton site branding, header ribbon, and "Who Are We?" photo settings
CREATE TABLE IF NOT EXISTS public.site_settings (
  id integer PRIMARY KEY DEFAULT 1 CHECK (id = 1),
  site_logo_url text NOT NULL DEFAULT '',
  site_logo_fit text NOT NULL DEFAULT 'contain' CHECK (site_logo_fit IN ('contain', 'cover')),
  site_logo_alt text NOT NULL DEFAULT 'CCTF Philippines Official Seal',
  site_logo_file_name text NOT NULL DEFAULT '',
  custom_logo_reset boolean NOT NULL DEFAULT false,
  who_are_we_photo_url text NOT NULL DEFAULT 'https://placehold.co/960x600/2D6A4F/FFFFFF?text=CCTF+Philippines+Nationwide+Action',
  who_are_we_photo_caption text NOT NULL DEFAULT 'Coordinating national climate resilience across 18 regional commands and 15 specialized functional units.',
  alert_ribbon_enabled boolean NOT NULL DEFAULT true,
  alert_ribbon_text text NOT NULL DEFAULT '2026 Nationwide Dry-Season Preparedness & Watershed Protection Protocol is now active across all regional commands.',
  contact_email text NOT NULL DEFAULT 'ootc.climatechangetaskforce@gmail.com',
  updated_at timestamptz NOT NULL DEFAULT now()
);

-- Regional Commands directory
CREATE TABLE IF NOT EXISTS public.regions (
  id text PRIMARY KEY,
  code text NOT NULL UNIQUE,
  name text NOT NULL,
  island_group text NOT NULL CHECK (island_group IN ('Luzon', 'Visayas', 'Mindanao')),
  director text NOT NULL,
  description text NOT NULL DEFAULT '',
  fb_url text NOT NULL DEFAULT '',
  photo_url text NOT NULL DEFAULT '',
  display_order integer NOT NULL DEFAULT 0,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

-- Special Commands directory
CREATE TABLE IF NOT EXISTS public.special_commands (
  id text PRIMARY KEY,
  name text NOT NULL UNIQUE,
  commander text NOT NULL,
  mandate text NOT NULL DEFAULT '',
  fb_url text NOT NULL DEFAULT '',
  photo_url text NOT NULL DEFAULT '',
  display_order integer NOT NULL DEFAULT 0,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

-- 6-Tier Organizational Structure nodes
CREATE TABLE IF NOT EXISTS public.org_nodes (
  id text PRIMARY KEY,
  parent_id text REFERENCES public.org_nodes(id) ON DELETE SET NULL,
  name text NOT NULL,
  role text NOT NULL,
  level text NOT NULL CHECK (
    level IN (
      'director_general',
      'commandant',
      'executive_commanders',
      'regional_directors',
      'special_command_commanders',
      'cctf_centers'
    )
  ),
  display_order integer NOT NULL DEFAULT 0,
  ref_type text CHECK (ref_type IS NULL OR ref_type IN ('regional', 'special')),
  ref_id text,
  photo_url text NOT NULL DEFAULT '',
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT org_nodes_no_self_parent CHECK (parent_id IS NULL OR parent_id <> id)
);

-- Per-officer assigned staff rosters
CREATE TABLE IF NOT EXISTS public.org_staff (
  id text PRIMARY KEY,
  org_node_id text NOT NULL REFERENCES public.org_nodes(id) ON DELETE CASCADE,
  name text NOT NULL,
  position text NOT NULL DEFAULT 'Staff Member',
  contact text NOT NULL DEFAULT '',
  photo_url text NOT NULL DEFAULT '',
  display_order integer NOT NULL DEFAULT 0,
  created_at timestamptz NOT NULL DEFAULT now()
);

-- National News, Regional Activities, and Special Command Posts
CREATE TABLE IF NOT EXISTS public.posts (
  id text PRIMARY KEY,
  category text NOT NULL CHECK (category IN ('national-news', 'regional', 'special-commands')),
  title text NOT NULL,
  summary text NOT NULL,
  body text NOT NULL DEFAULT '',
  published_date date NOT NULL DEFAULT CURRENT_DATE,
  region_id text REFERENCES public.regions(id) ON DELETE SET NULL,
  special_command_id text REFERENCES public.special_commands(id) ON DELETE SET NULL,
  office text NOT NULL DEFAULT '',
  photo_url text NOT NULL DEFAULT '',
  attachment_name text NOT NULL DEFAULT '',
  attachment_type text NOT NULL DEFAULT '',
  attachment_url text NOT NULL DEFAULT '',
  status text NOT NULL DEFAULT 'published' CHECK (status IN ('published', 'draft')),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

-- Official Policy Issuances & Guidance Repository
CREATE TABLE IF NOT EXISTS public.issuances (
  id text PRIMARY KEY,
  date_issued date NOT NULL DEFAULT CURRENT_DATE,
  number text NOT NULL,
  office text NOT NULL,
  doc_type text NOT NULL,
  title text NOT NULL,
  summary text NOT NULL,
  file_name text NOT NULL DEFAULT '',
  file_url text NOT NULL DEFAULT '',
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

-- Core Governance Documents (By-Laws, Strategic Plan, Road Map)
CREATE TABLE IF NOT EXISTS public.governance_docs (
  id text PRIMARY KEY,
  title text NOT NULL,
  subtitle text NOT NULL DEFAULT '',
  updated_label text NOT NULL DEFAULT '',
  summary text NOT NULL DEFAULT '',
  file_name text NOT NULL DEFAULT '',
  file_url text NOT NULL DEFAULT '',
  display_order integer NOT NULL DEFAULT 0,
  updated_at timestamptz NOT NULL DEFAULT now()
);

-- Public Feedback & Field Report Submissions (Admin-only read!)
CREATE TABLE IF NOT EXISTS public.feedback_submissions (
  id text PRIMARY KEY,
  name text NOT NULL CHECK (char_length(name) BETWEEN 1 AND 200),
  email text NOT NULL CHECK (char_length(email) BETWEEN 3 AND 254),
  sector text NOT NULL DEFAULT 'National / General' CHECK (char_length(sector) <= 200),
  category text NOT NULL CHECK (category IN ('Inquiry', 'Field Report', 'Suggestion', 'Technical Issue')),
  subject text NOT NULL CHECK (char_length(subject) BETWEEN 1 AND 250),
  message text NOT NULL CHECK (char_length(message) BETWEEN 1 AND 5000),
  submitted_date date NOT NULL DEFAULT CURRENT_DATE,
  email_status text NOT NULL DEFAULT 'pending' CHECK (email_status IN ('pending', 'sent', 'failed', 'logged_only')),
  email_error text,
  status text NOT NULL DEFAULT 'new' CHECK (status IN ('new', 'reviewed', 'resolved')),
  created_at timestamptz NOT NULL DEFAULT now()
);

-- Email Alert Subscribers (Admin-only read! Unsubscribe token stays private)
CREATE TABLE IF NOT EXISTS public.subscribers (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  email text NOT NULL UNIQUE CHECK (char_length(email) BETWEEN 3 AND 254),
  status text NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'unsubscribed')),
  unsubscribe_token uuid NOT NULL DEFAULT gen_random_uuid() UNIQUE,
  subscribed_at date NOT NULL DEFAULT CURRENT_DATE,
  created_at timestamptz NOT NULL DEFAULT now()
);

-- ============================================================================
-- 3. INDEXES (Performance & Archive Search)
-- ============================================================================

CREATE INDEX IF NOT EXISTS idx_regions_group_order ON public.regions (island_group, display_order);
CREATE INDEX IF NOT EXISTS idx_special_commands_order ON public.special_commands (display_order);
CREATE INDEX IF NOT EXISTS idx_org_nodes_parent ON public.org_nodes (parent_id);
CREATE INDEX IF NOT EXISTS idx_org_nodes_level_order ON public.org_nodes (level, display_order);
CREATE INDEX IF NOT EXISTS idx_org_nodes_ref ON public.org_nodes (ref_type, ref_id);
CREATE INDEX IF NOT EXISTS idx_org_staff_node ON public.org_staff (org_node_id, display_order);

CREATE INDEX IF NOT EXISTS idx_posts_category_date ON public.posts (category, published_date DESC);
CREATE INDEX IF NOT EXISTS idx_posts_region ON public.posts (region_id);
CREATE INDEX IF NOT EXISTS idx_posts_special ON public.posts (special_command_id);
CREATE INDEX IF NOT EXISTS idx_posts_fts ON public.posts USING gin (
  to_tsvector('english', coalesce(title, '') || ' ' || coalesce(summary, '') || ' ' || coalesce(body, '') || ' ' || coalesce(office, ''))
);

CREATE INDEX IF NOT EXISTS idx_issuances_date ON public.issuances (date_issued DESC);
CREATE INDEX IF NOT EXISTS idx_issuances_office ON public.issuances (office);
CREATE INDEX IF NOT EXISTS idx_issuances_fts ON public.issuances USING gin (
  to_tsvector('english', coalesce(number, '') || ' ' || coalesce(title, '') || ' ' || coalesce(summary, '') || ' ' || coalesce(office, ''))
);

CREATE INDEX IF NOT EXISTS idx_feedback_created ON public.feedback_submissions (created_at DESC);
CREATE INDEX IF NOT EXISTS idx_feedback_email_recent ON public.feedback_submissions (lower(email), created_at DESC);
CREATE INDEX IF NOT EXISTS idx_subscribers_active ON public.subscribers (status) WHERE status = 'active';

-- ============================================================================
-- 4. TRIGGERS (Timestamps + Hierarchy Cycle Protection)
-- ============================================================================

DROP TRIGGER IF EXISTS trg_site_settings_updated_at ON public.site_settings;
CREATE TRIGGER trg_site_settings_updated_at
  BEFORE UPDATE ON public.site_settings
  FOR EACH ROW EXECUTE FUNCTION public.handle_updated_at();

DROP TRIGGER IF EXISTS trg_regions_updated_at ON public.regions;
CREATE TRIGGER trg_regions_updated_at
  BEFORE UPDATE ON public.regions
  FOR EACH ROW EXECUTE FUNCTION public.handle_updated_at();

DROP TRIGGER IF EXISTS trg_special_commands_updated_at ON public.special_commands;
CREATE TRIGGER trg_special_commands_updated_at
  BEFORE UPDATE ON public.special_commands
  FOR EACH ROW EXECUTE FUNCTION public.handle_updated_at();

DROP TRIGGER IF EXISTS trg_org_nodes_updated_at ON public.org_nodes;
CREATE TRIGGER trg_org_nodes_updated_at
  BEFORE UPDATE ON public.org_nodes
  FOR EACH ROW EXECUTE FUNCTION public.handle_updated_at();

DROP TRIGGER IF EXISTS trg_posts_updated_at ON public.posts;
CREATE TRIGGER trg_posts_updated_at
  BEFORE UPDATE ON public.posts
  FOR EACH ROW EXECUTE FUNCTION public.handle_updated_at();

DROP TRIGGER IF EXISTS trg_issuances_updated_at ON public.issuances;
CREATE TRIGGER trg_issuances_updated_at
  BEFORE UPDATE ON public.issuances
  FOR EACH ROW EXECUTE FUNCTION public.handle_updated_at();

DROP TRIGGER IF EXISTS trg_governance_docs_updated_at ON public.governance_docs;
CREATE TRIGGER trg_governance_docs_updated_at
  BEFORE UPDATE ON public.governance_docs
  FOR EACH ROW EXECUTE FUNCTION public.handle_updated_at();

-- Prevents circular reporting chains in org_nodes at the database level
CREATE OR REPLACE FUNCTION public.validate_org_node_hierarchy()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
  has_cycle boolean := false;
BEGIN
  IF NEW.parent_id IS NULL THEN
    RETURN NEW;
  END IF;

  IF NEW.parent_id = NEW.id THEN
    RAISE EXCEPTION 'An org node cannot report to itself.';
  END IF;

  WITH RECURSIVE ancestors AS (
    SELECT id, parent_id
    FROM public.org_nodes
    WHERE id = NEW.parent_id
    UNION ALL
    SELECT n.id, n.parent_id
    FROM public.org_nodes n
    INNER JOIN ancestors a ON n.id = a.parent_id
    WHERE a.parent_id IS NOT NULL
  )
  SELECT EXISTS (SELECT 1 FROM ancestors WHERE id = NEW.id) INTO has_cycle;

  IF has_cycle THEN
    RAISE EXCEPTION 'Invalid reporting line: this parent creates a circular hierarchy.';
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_org_nodes_validate_hierarchy ON public.org_nodes;
CREATE TRIGGER trg_org_nodes_validate_hierarchy
  BEFORE INSERT OR UPDATE OF parent_id ON public.org_nodes
  FOR EACH ROW EXECUTE FUNCTION public.validate_org_node_hierarchy();

-- ============================================================================
-- 5. ROW-LEVEL SECURITY (RLS) POLICIES
-- ============================================================================

ALTER TABLE public.app_admins ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.site_settings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.regions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.special_commands ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.org_nodes ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.org_staff ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.posts ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.issuances ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.governance_docs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.feedback_submissions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.subscribers ENABLE ROW LEVEL SECURITY;

-- app_admins: Users may inspect only their own membership; writes blocked from API
DROP POLICY IF EXISTS "app_admins_select_self" ON public.app_admins;
CREATE POLICY "app_admins_select_self"
  ON public.app_admins FOR SELECT
  TO authenticated
  USING (user_id = auth.uid());

-- site_settings
DROP POLICY IF EXISTS "site_settings_public_read" ON public.site_settings;
CREATE POLICY "site_settings_public_read"
  ON public.site_settings FOR SELECT
  TO anon, authenticated
  USING (true);

DROP POLICY IF EXISTS "site_settings_admin_write" ON public.site_settings;
CREATE POLICY "site_settings_admin_write"
  ON public.site_settings FOR ALL
  TO authenticated
  USING (public.is_cctf_admin())
  WITH CHECK (public.is_cctf_admin());

-- regions
DROP POLICY IF EXISTS "regions_public_read" ON public.regions;
CREATE POLICY "regions_public_read"
  ON public.regions FOR SELECT
  TO anon, authenticated
  USING (true);

DROP POLICY IF EXISTS "regions_admin_write" ON public.regions;
CREATE POLICY "regions_admin_write"
  ON public.regions FOR ALL
  TO authenticated
  USING (public.is_cctf_admin())
  WITH CHECK (public.is_cctf_admin());

-- special_commands
DROP POLICY IF EXISTS "special_commands_public_read" ON public.special_commands;
CREATE POLICY "special_commands_public_read"
  ON public.special_commands FOR SELECT
  TO anon, authenticated
  USING (true);

DROP POLICY IF EXISTS "special_commands_admin_write" ON public.special_commands;
CREATE POLICY "special_commands_admin_write"
  ON public.special_commands FOR ALL
  TO authenticated
  USING (public.is_cctf_admin())
  WITH CHECK (public.is_cctf_admin());

-- org_nodes
DROP POLICY IF EXISTS "org_nodes_public_read" ON public.org_nodes;
CREATE POLICY "org_nodes_public_read"
  ON public.org_nodes FOR SELECT
  TO anon, authenticated
  USING (true);

DROP POLICY IF EXISTS "org_nodes_admin_write" ON public.org_nodes;
CREATE POLICY "org_nodes_admin_write"
  ON public.org_nodes FOR ALL
  TO authenticated
  USING (public.is_cctf_admin())
  WITH CHECK (public.is_cctf_admin());

-- org_staff
DROP POLICY IF EXISTS "org_staff_public_read" ON public.org_staff;
CREATE POLICY "org_staff_public_read"
  ON public.org_staff FOR SELECT
  TO anon, authenticated
  USING (true);

DROP POLICY IF EXISTS "org_staff_admin_write" ON public.org_staff;
CREATE POLICY "org_staff_admin_write"
  ON public.org_staff FOR ALL
  TO authenticated
  USING (public.is_cctf_admin())
  WITH CHECK (public.is_cctf_admin());

-- posts: public sees published only; admin sees & manages all
DROP POLICY IF EXISTS "posts_public_read_published" ON public.posts;
CREATE POLICY "posts_public_read_published"
  ON public.posts FOR SELECT
  TO anon, authenticated
  USING (status = 'published' OR public.is_cctf_admin());

DROP POLICY IF EXISTS "posts_admin_write" ON public.posts;
CREATE POLICY "posts_admin_write"
  ON public.posts FOR ALL
  TO authenticated
  USING (public.is_cctf_admin())
  WITH CHECK (public.is_cctf_admin());

-- issuances
DROP POLICY IF EXISTS "issuances_public_read" ON public.issuances;
CREATE POLICY "issuances_public_read"
  ON public.issuances FOR SELECT
  TO anon, authenticated
  USING (true);

DROP POLICY IF EXISTS "issuances_admin_write" ON public.issuances;
CREATE POLICY "issuances_admin_write"
  ON public.issuances FOR ALL
  TO authenticated
  USING (public.is_cctf_admin())
  WITH CHECK (public.is_cctf_admin());

-- governance_docs
DROP POLICY IF EXISTS "governance_docs_public_read" ON public.governance_docs;
CREATE POLICY "governance_docs_public_read"
  ON public.governance_docs FOR SELECT
  TO anon, authenticated
  USING (true);

DROP POLICY IF EXISTS "governance_docs_admin_write" ON public.governance_docs;
CREATE POLICY "governance_docs_admin_write"
  ON public.governance_docs FOR ALL
  TO authenticated
  USING (public.is_cctf_admin())
  WITH CHECK (public.is_cctf_admin());

-- feedback_submissions: PUBLIC CAN NEVER READ (PII protection)
-- Primary path uses submit-feedback Edge Function (service_role);
-- Fallback policy permits safe insert-only logging if Edge Function is not yet deployed.
DROP POLICY IF EXISTS "feedback_public_insert_fallback" ON public.feedback_submissions;
CREATE POLICY "feedback_public_insert_fallback"
  ON public.feedback_submissions FOR INSERT
  TO anon, authenticated
  WITH CHECK (status = 'new' AND email_status = 'logged_only');

DROP POLICY IF EXISTS "feedback_admin_read" ON public.feedback_submissions;
CREATE POLICY "feedback_admin_read"
  ON public.feedback_submissions FOR SELECT
  TO authenticated
  USING (public.is_cctf_admin());

DROP POLICY IF EXISTS "feedback_admin_update_delete" ON public.feedback_submissions;
CREATE POLICY "feedback_admin_update_delete"
  ON public.feedback_submissions FOR UPDATE
  TO authenticated
  USING (public.is_cctf_admin())
  WITH CHECK (public.is_cctf_admin());

DROP POLICY IF EXISTS "feedback_admin_delete" ON public.feedback_submissions;
CREATE POLICY "feedback_admin_delete"
  ON public.feedback_submissions FOR DELETE
  TO authenticated
  USING (public.is_cctf_admin());

-- subscribers: PUBLIC CAN NEVER READ (RA 10173 privacy protection)
-- Primary path uses manage-subscribers Edge Function (service_role);
-- Fallback policy permits safe insert-only subscription if Edge Function is not yet deployed.
DROP POLICY IF EXISTS "subscribers_public_insert_fallback" ON public.subscribers;
CREATE POLICY "subscribers_public_insert_fallback"
  ON public.subscribers FOR INSERT
  TO anon, authenticated
  WITH CHECK (status = 'active');

DROP POLICY IF EXISTS "subscribers_admin_select" ON public.subscribers;
CREATE POLICY "subscribers_admin_select"
  ON public.subscribers FOR SELECT
  TO authenticated
  USING (public.is_cctf_admin());

DROP POLICY IF EXISTS "subscribers_admin_update" ON public.subscribers;
CREATE POLICY "subscribers_admin_update"
  ON public.subscribers FOR UPDATE
  TO authenticated
  USING (public.is_cctf_admin())
  WITH CHECK (public.is_cctf_admin());

DROP POLICY IF EXISTS "subscribers_admin_delete" ON public.subscribers;
CREATE POLICY "subscribers_admin_delete"
  ON public.subscribers FOR DELETE
  TO authenticated
  USING (public.is_cctf_admin());

-- ============================================================================
-- 6. SUPABASE STORAGE BUCKETS & POLICIES
-- ============================================================================

INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES
  (
    'site-branding',
    'site-branding',
    true,
    10485760, -- 10 MB
    ARRAY['image/png', 'image/jpeg', 'image/webp', 'image/svg+xml']
  ),
  (
    'org-photos',
    'org-photos',
    true,
    5242880, -- 5 MB
    ARRAY['image/png', 'image/jpeg', 'image/webp']
  ),
  (
    'post-media',
    'post-media',
    true,
    26214400, -- 25 MB
    ARRAY[
      'image/png', 'image/jpeg', 'image/webp',
      'application/pdf',
      'application/msword',
      'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
      'application/vnd.ms-excel',
      'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      'application/vnd.ms-powerpoint',
      'application/vnd.openxmlformats-officedocument.presentationml.presentation',
      'text/csv'
    ]
  ),
  (
    'issuances',
    'issuances',
    true,
    26214400, -- 25 MB
    ARRAY[
      'application/pdf',
      'application/msword',
      'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
      'application/vnd.ms-excel',
      'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      'application/vnd.ms-powerpoint',
      'application/vnd.openxmlformats-officedocument.presentationml.presentation'
    ]
  ),
  (
    'governance-docs',
    'governance-docs',
    true,
    26214400, -- 25 MB
    ARRAY[
      'application/pdf',
      'application/msword',
      'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
      'application/vnd.ms-powerpoint',
      'application/vnd.openxmlformats-officedocument.presentationml.presentation'
    ]
  )
ON CONFLICT (id) DO UPDATE SET
  public = EXCLUDED.public,
  file_size_limit = EXCLUDED.file_size_limit,
  allowed_mime_types = EXCLUDED.allowed_mime_types;

-- Public read access for CCTF public asset buckets
DROP POLICY IF EXISTS "cctf_storage_public_read" ON storage.objects;
CREATE POLICY "cctf_storage_public_read"
  ON storage.objects FOR SELECT
  TO anon, authenticated
  USING (bucket_id IN ('site-branding', 'org-photos', 'post-media', 'issuances', 'governance-docs'));

-- Admin-only upload / overwrite / delete access
DROP POLICY IF EXISTS "cctf_storage_admin_insert" ON storage.objects;
CREATE POLICY "cctf_storage_admin_insert"
  ON storage.objects FOR INSERT
  TO authenticated
  WITH CHECK (
    public.is_cctf_admin()
    AND bucket_id IN ('site-branding', 'org-photos', 'post-media', 'issuances', 'governance-docs')
  );

DROP POLICY IF EXISTS "cctf_storage_admin_update" ON storage.objects;
CREATE POLICY "cctf_storage_admin_update"
  ON storage.objects FOR UPDATE
  TO authenticated
  USING (
    public.is_cctf_admin()
    AND bucket_id IN ('site-branding', 'org-photos', 'post-media', 'issuances', 'governance-docs')
  )
  WITH CHECK (
    public.is_cctf_admin()
    AND bucket_id IN ('site-branding', 'org-photos', 'post-media', 'issuances', 'governance-docs')
  );

DROP POLICY IF EXISTS "cctf_storage_admin_delete" ON storage.objects;
CREATE POLICY "cctf_storage_admin_delete"
  ON storage.objects FOR DELETE
  TO authenticated
  USING (
    public.is_cctf_admin()
    AND bucket_id IN ('site-branding', 'org-photos', 'post-media', 'issuances', 'governance-docs')
  );

-- ============================================================================
-- 7. IDEMPOTENT SEED DATA (Matches Existing CCTF Philippines Portal Exactly)
-- ============================================================================

INSERT INTO public.site_settings (id)
VALUES (1)
ON CONFLICT (id) DO NOTHING;

INSERT INTO public.regions (id, code, name, island_group, director, description, fb_url, photo_url, display_order) VALUES
  ('CAR', 'CAR', 'Cordillera Administrative Region', 'Luzon', 'RD DR MIGUEL MOLDERO', 'Highland watershed protection, forest conservation, and community resilience operations across the Cordillera.', 'https://www.facebook.com/', '', 1),
  ('NCR', 'NCR', 'National Capital Region', 'Luzon', 'RD MAGEN CHUA CANTOR', 'Urban climate adaptation, air quality initiatives, and metropolitan disaster preparedness coordination.', 'https://www.facebook.com/', '', 2),
  ('R1', 'Region 1', 'Ilocos Region', 'Luzon', 'RD RET COL EDGAR REYNANTE', 'Coastal resilience, agricultural adaptation, and regional volunteer mobilization in Northwestern Luzon.', 'https://www.facebook.com/', '', 3),
  ('R2', 'Region 2', 'Cagayan Valley', 'Luzon', 'GEN MIGUEL T PUYAO JR', 'River basin monitoring, flood mitigation preparedness, and agro-ecological sustainability programs.', 'https://www.facebook.com/', '', 4),
  ('R3', 'Region 3', 'Central Luzon', 'Luzon', 'DR CRIZ GARRIDO', 'Integrated water resource stewardship, clean energy advocacy, and municipal climate action support.', 'https://www.facebook.com/', '', 5),
  ('R4A', 'Region 4A', 'CALABARZON', 'Luzon', 'RET COL CEASAR VILLAREIZ', 'Industrial safety compliance, lake basin rehabilitation, and multi-sector climate education.', 'https://www.facebook.com/', '', 6),
  ('R4B', 'Region 4B', 'MIMAROPA', 'Luzon', 'COSME BONG MAGRAMO', 'Island ecosystem protection, marine biodiversity conservation, and coastal livelihood resilience.', 'https://www.facebook.com/', '', 7),
  ('R5', 'Region 5', 'Bicol Region', 'Luzon', 'RET CMDR GIOVANNI BERGANTIN', 'Disaster risk reduction, volcanic and typhoon resilience coordination, and reforestation drives.', 'https://www.facebook.com/', '', 8),
  ('R6', 'Region 6', 'Western Visayas', 'Visayas', 'LT COL AGUSTIN ARCENA', 'Coastal restoration, agricultural resilience, and province-wide environmental enforcement support.', 'https://www.facebook.com/', '', 9),
  ('NIR', 'NIR', 'Negros Island Region', 'Visayas', 'RD JUJIN VIDAL', 'Bioregional conservation, sustainable land use advocacy, and renewable energy transition partnerships.', 'https://www.facebook.com/', '', 10),
  ('R7', 'Region 7', 'Central Visayas', 'Visayas', 'DR GAMALIEL C ERMAC', 'Urban sustainability, coral reef conservation initiatives, and local government climate planning.', 'https://www.facebook.com/', '', 11),
  ('R8', 'Region 8', 'Eastern Visayas', 'Visayas', 'DR SORNA C.RICHARDSON', 'Post-disaster build-back-better advocacy, mangrove protection, and community climate literacy.', 'https://www.facebook.com/', '', 12),
  ('R9', 'Region 9', 'Zamboanga Peninsula', 'Mindanao', 'RET CAPT ROBELINE REYES CARPIO', 'Peninsular coastal defense, fisheries sustainability, and youth-led environmental campaigns.', 'https://www.facebook.com/', '', 13),
  ('R10', 'Region 10', 'Northern Mindanao', 'Mindanao', 'ENGR WEL TAN COMANDA', 'Watershed rehabilitation, green infrastructure advocacy, and upland biodiversity protection.', 'https://www.facebook.com/', '', 14),
  ('R11', 'Region 11', 'Davao Region', 'Mindanao', 'RICHARD DALION ROMERO', 'Climate-smart agriculture, solid waste management partnerships, and regional response readiness.', 'https://www.facebook.com/', '', 15),
  ('R12', 'Region 12', 'SOCCSKSARGEN', 'Mindanao', 'ENGR ARIEL LABASANO', 'Agricultural watershed conservation, eco-tourism integration, and local resilience councils.', 'https://www.facebook.com/', '', 16),
  ('R13', 'Region 13', 'Caraga', 'Mindanao', 'RET COL MIRANILO MIRANDA', 'Responsible resource stewardship, forest corridor protection, and wetland conservation.', 'https://www.facebook.com/', '', 17),
  ('BARMM', 'BARMM', 'Bangsamoro Autonomous Region in Muslim Mindanao', 'Mindanao', 'RD DR ARNOLD FERNANDEZ', 'Community-anchored environmental governance, marshland protection, and peace-linked resilience initiatives.', 'https://www.facebook.com/', '', 18)
ON CONFLICT (id) DO NOTHING;

INSERT INTO public.special_commands (id, name, commander, mandate, fb_url, photo_url, display_order) VALUES
  ('SC1', 'AQUATIC', 'DR. MANUEL BUHISAN', 'Protection of marine, coastal, and freshwater ecosystems across the archipelago.', 'https://www.facebook.com/', '', 1),
  ('SC2', 'CHAPLAINCY', 'DR. BONIFACIO FRANE', 'Spiritual guidance, ethical stewardship advocacy, and community morale support during operations.', 'https://www.facebook.com/', '', 2),
  ('SC3', 'DISASTER RESPONSE & CLIMATE RESILIENCE', 'GALMA ARCILLA', 'Rapid climate-related emergency coordination, preparedness drills, and community resilience building.', 'https://www.facebook.com/', '', 3),
  ('SC4', 'ENVIRONMENTAL PROTECTION & ENFORCEMENT', 'CLEF GONADAN', 'Monitoring, reporting, and coordination on environmental protection standards and compliance.', 'https://www.facebook.com/', '', 4),
  ('SC5', 'INDUSTRIAL ENVIRONMENTAL SAFETY & POLLUTION CONTROL', 'COL. JERITO ADIGUE', 'Industrial emissions awareness, pollution prevention, and workplace environmental safety.', 'https://www.facebook.com/', '', 5),
  ('SC6', 'GREEN ADAPTATION FOR ROAD SAFETY & SUSTAINABILITY', 'ROY DADEZ', 'Sustainable transport advocacy, roadside greening, and climate-resilient mobility awareness.', 'https://www.facebook.com/', '', 6),
  ('SC7', 'INTERNATIONAL MEDIA AFFAIRS', 'DR. LUCILA SANCHEZ DE LA CRUZ', 'Global communications, public diplomacy, and verified climate action storytelling.', 'https://www.facebook.com/', '', 7),
  ('SC8', 'LAND MANAGEMENT', 'ENGR. ANGEL T. PORMALEJO', 'Responsible land-use advocacy, erosion mitigation, and spatial sustainability planning.', 'https://www.facebook.com/', '', 8),
  ('SC9', 'REFORESTATION & BIODIVERSITY', 'MODESTO BUENDIA', 'Native tree-growing campaigns, habitat corridors, and biodiversity conservation.', 'https://www.facebook.com/', '', 9),
  ('SC10', 'SCIENCE & TECHNOLOGY FOR ENVIRONMENT', 'DR. RICHARD NIXON GOMEZ', 'Applied environmental research, data-driven solutions, and green innovation transfer.', 'https://www.facebook.com/', '', 10),
  ('SC11', 'SOCIAL SERVICES & COOPERATIVE', 'RUTH RANCES', 'Livelihood support, cooperative strengthening, and vulnerable sector climate assistance.', 'https://www.facebook.com/', '', 11),
  ('SC12', 'STATE COUNCILORS', 'BISHOP ROMMEL MARAYA', 'Advisory council guidance, inter-faith collaboration, and policy alignment support.', 'https://www.facebook.com/', '', 12),
  ('SC13', 'YOUTH', 'DR. REY MAMUAD', 'Youth climate leadership development, campus chapters, and civic action mobilization.', 'https://www.facebook.com/', '', 13),
  ('SC14', 'ECO TOURISM', 'ENGR. RACHEL AURELIO', 'Low-impact tourism standards, heritage site preservation, and community eco-enterprise.', 'https://www.facebook.com/', '', 14),
  ('SC15', 'INTERNATIONAL AFFAIRS', 'DOC RICKY', 'Cross-border climate cooperation, international partnerships, and global forum representation.', 'https://www.facebook.com/', '', 15)
ON CONFLICT (id) DO NOTHING;

-- Executive nodes first so foreign keys on parent_id resolve cleanly
INSERT INTO public.org_nodes (id, parent_id, name, role, level, display_order, ref_type, ref_id, photo_url) VALUES
  ('EXEC-DG', NULL, 'COMMISSIONER ALBERT DELA CRUZ', 'Director General', 'director_general', 1, NULL, NULL, ''),
  ('EXEC-CMD', 'EXEC-DG', 'RET BGEN GERARDO M ZAMUDIO JR', 'Commandant', 'commandant', 1, NULL, NULL, '')
ON CONFLICT (id) DO NOTHING;

-- Linked Regional Director nodes (Tier 4)
INSERT INTO public.org_nodes (id, parent_id, name, role, level, display_order, ref_type, ref_id, photo_url)
SELECT
  'NODE-' || r.id,
  'EXEC-CMD',
  r.director,
  'Regional Director — ' || r.code,
  'regional_directors',
  r.display_order,
  'regional',
  r.id,
  r.photo_url
FROM public.regions r
ON CONFLICT (id) DO NOTHING;

-- Linked Special Command Commander nodes (Tier 5)
INSERT INTO public.org_nodes (id, parent_id, name, role, level, display_order, ref_type, ref_id, photo_url)
SELECT
  'NODE-' || sc.id,
  'EXEC-CMD',
  sc.commander,
  'Commander — ' || sc.name,
  'special_command_commanders',
  sc.display_order,
  'special',
  sc.id,
  sc.photo_url
FROM public.special_commands sc
ON CONFLICT (id) DO NOTHING;

INSERT INTO public.posts (id, category, title, summary, body, published_date, region_id, special_command_id, office, photo_url, attachment_name, attachment_type, attachment_url, status) VALUES
  (
    'POST-101',
    'national-news',
    'CCTF Philippines Releases 2026 National Climate Resilience Coordination Brief',
    'The Executive Command convenes all 18 regional directors and 15 special command leads to align field priorities, community adaptation programs, and public reporting standards for 2026.',
    'The Climate Change Task Force (CCTF) Philippines officially issued its 2026 National Climate Resilience Coordination Brief following a nationwide joint command conference. Key priorities include strengthened watershed rehabilitation, faster regional incident reporting, expanded youth climate education chapters, and unified public transparency across all Task Force portals.',
    '2026-12-10',
    NULL,
    NULL,
    'Office of the Director General',
    'https://placehold.co/960x480/01665E/FFFFFF?text=CCTF+National+Briefing',
    'CCTF_2026_Coordination_Brief.pdf',
    'PDF Document',
    '',
    'published'
  ),
  (
    'POST-102',
    'regional',
    'NCR Regional Command Conducts Urban Drainage & Green Corridor Assessment',
    'Volunteer teams and partner barangays assessed priority flood-prone corridors to improve urban rainwater retention and public safety readiness.',
    'Led by the NCR Regional Command, Task Force personnel completed a multi-city walkthrough focused on rainwater drainage integrity, urban canopy expansion, and barangay-level early warning readiness. Findings were compiled into a local action memo for municipal partners.',
    '2026-12-06',
    'NCR',
    NULL,
    'Regional Command — NCR',
    'https://placehold.co/800x420/1B4332/FFFFFF?text=NCR+Field+Assessment',
    '',
    '',
    '',
    'published'
  ),
  (
    'POST-103',
    'special-commands',
    'Reforestation & Biodiversity Command Launches Native Seedling Nursery Network',
    'New community-managed nurseries will supply native tree seedlings to regional commands for long-term watershed recovery.',
    'The Reforestation & Biodiversity Special Command inaugurated its decentralized native seedling nursery program in collaboration with local cooperatives and regional chapters. Each nursery prioritizes indigenous species suited to local soil and rainfall conditions.',
    '2026-11-28',
    NULL,
    'SC9',
    'Reforestation & Biodiversity Command',
    '',
    'Native_Nursery_Technical_Guide.pdf',
    'PDF Document',
    '',
    'published'
  ),
  (
    'POST-104',
    'national-news',
    'Inter-Command Dialogue Advances Coastal & Aquatic Ecosystem Stewardship',
    'Representatives from Aquatic, Eco Tourism, and coastal regional commands adopt joint monitoring protocols.',
    'Coastal regional commands met with the Aquatic and Eco Tourism Special Commands to standardize community reporting on shoreline degradation, mangrove health, and sustainable local eco-tourism practices.',
    '2026-11-15',
    NULL,
    'SC1',
    'Office of the Commandant',
    'https://placehold.co/800x420/01665E/FFFFFF?text=Coastal+Stewardship+Dialogue',
    '',
    '',
    '',
    'published'
  ),
  (
    'POST-105',
    'regional',
    'CAR Highland Watershed Monitoring & Community Resilience Workshop',
    'Local educators, volunteers, and regional leaders review upland soil conservation strategies.',
    'The Cordillera Administrative Region Command completed a two-day workshop focused on upland watershed stewardship, community-led slope stabilization, and local climate adaptation planning.',
    '2026-11-02',
    'CAR',
    NULL,
    'Regional Command — CAR',
    '',
    'CAR_Watershed_Summary_2026.pdf',
    'PDF Document',
    '',
    'published'
  )
ON CONFLICT (id) DO NOTHING;

INSERT INTO public.issuances (id, date_issued, number, office, doc_type, title, summary, file_name, file_url) VALUES
  ('ISS-001', '2026-12-01', 'MC-2026-014', 'Office of the Director General', 'Memorandum Circular', 'Standard Public Reporting & Documentation Guidelines for All Commands', 'Establishes uniform formatting, photo attribution, and monthly filing schedules for National News, Regional Activities, and Special Command reports.', 'MC-2026-014_Reporting_Guidelines.pdf', ''),
  ('ISS-002', '2026-11-18', 'AD-2026-009', 'Office of the Commandant', 'Advisory', 'Dry-Season Preparedness & Watershed Protection Readiness Protocol', 'Directs all 18 regional commands to coordinate with local partners on water conservation outreach and fire-prevention monitoring.', 'AD-2026-009_Readiness_Protocol.pdf', ''),
  ('ISS-003', '2026-10-29', 'PC-2026-005', 'Science & Technology Command', 'Policy Circular', 'Data Verification Standards for Community Environmental Monitoring', 'Outlines verification checklists for citizen-science observations and regional field assessments.', 'PC-2026-005_Data_Verification.pdf', ''),
  ('ISS-004', '2026-09-12', 'SO-2026-021', 'Office of the Director General', 'Special Order', 'Designation of Updated Regional and Special Command Focal Officers', 'Confirms official reporting lines and updated directory designations across executive, regional, and special commands.', 'SO-2026-021_Focal_Officers.pdf', '')
ON CONFLICT (id) DO NOTHING;

INSERT INTO public.governance_docs (id, title, subtitle, updated_label, summary, file_name, file_url, display_order) VALUES
  ('GOV-1', 'By-Laws', 'Organizational Charter & Operating Principles', '2026 Edition', 'Defines the official structure, executive authority, membership responsibilities, regional command mandates, and transparency standards of CCTF Philippines.', 'CCTF_Philippines_By-Laws_2026.pdf', '', 1),
  ('GOV-2', 'Strategic Plan', 'Multi-Year Climate Action Framework', '2025–2030', 'Outlines long-term Task Force goals covering ecosystem restoration, disaster resilience, policy advocacy, youth engagement, and cross-sector partnerships.', 'CCTF_Strategic_Plan_2025-2030.pdf', '', 2),
  ('GOV-3', 'Road Map', 'Phased Execution & Annual Milestones', '2026 Q4 Revision', 'Details quarterly deliverables for national briefings, regional mobilization targets, special command initiatives, and public portal enhancements.', 'CCTF_Implementation_Road_Map.pdf', '', 3)
ON CONFLICT (id) DO NOTHING;

-- ============================================================================
-- 8. NEXT STEP: GRANT YOUR SINGLE ADMIN ACCOUNT (Run AFTER creating user)
-- ============================================================================
-- After creating your admin email/password inside:
--   Supabase Dashboard -> Authentication -> Users -> Add user
-- run the snippet below replacing YOUR_ADMIN_EMAIL:
--
--   INSERT INTO public.app_admins (user_id, email, role)
--   SELECT id, email, 'super_admin'
--   FROM auth.users
--   WHERE lower(email) = lower('YOUR_ADMIN_EMAIL')
--   ON CONFLICT (user_id) DO NOTHING;
-- ============================================================================