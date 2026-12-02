-- PapeLemi R14.2: session-scoped active store + tenant isolation.
-- PREPARATION ONLY: replay locally; do not apply to hosted Supabase without a separate approval.
-- The current engine tables are seeded with PapeLemi data only. Existing rows are backfilled
-- to the PapeLemi registry UUID; no Emporio business data is imported.

ALTER TABLE public.stores
  ADD COLUMN IF NOT EXISTS id uuid,
  ADD COLUMN IF NOT EXISTS logo_url text;

UPDATE public.stores
SET id = gen_random_uuid()
WHERE id IS NULL;

ALTER TABLE public.stores
  ALTER COLUMN id SET DEFAULT gen_random_uuid(),
  ALTER COLUMN id SET NOT NULL;

CREATE UNIQUE INDEX IF NOT EXISTS stores_id_uidx ON public.stores(id);

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid='public.stores'::regclass AND conname='stores_id_key') THEN
    ALTER TABLE public.stores ADD CONSTRAINT stores_id_key UNIQUE USING INDEX stores_id_uidx;
  END IF;
END $$;

ALTER TABLE public.stores ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.stores FROM PUBLIC, anon, authenticated;
GRANT ALL ON TABLE public.stores TO service_role;

CREATE TABLE IF NOT EXISTS papelemi_private.user_store_context (
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  session_id uuid NOT NULL,
  store_id uuid NOT NULL REFERENCES public.stores(id) ON UPDATE CASCADE ON DELETE CASCADE,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (user_id, session_id)
);

ALTER TABLE papelemi_private.user_store_context ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE papelemi_private.user_store_context FROM PUBLIC, anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION papelemi_private.has_store_membership(_user_id uuid, _store_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, papelemi_engine, pg_temp
AS $$
  SELECT _user_id IS NOT NULL
    AND _user_id = (SELECT auth.uid())
    AND EXISTS (
      SELECT 1
      FROM public.user_roles ur
      JOIN public.stores s ON s.store_key = ur.store_key
      WHERE ur.user_id = _user_id
        AND s.id = _store_id
        AND s.is_active IS TRUE
        AND ur.role::text IN ('admin', 'editor')
    );
$$;

CREATE OR REPLACE FUNCTION papelemi_private.current_store_id()
RETURNS uuid
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, papelemi_engine, pg_temp
AS $$
  SELECT COALESCE(
    (
      SELECT ctx.store_id
      FROM papelemi_private.user_store_context ctx
      WHERE ctx.user_id = (SELECT auth.uid())
        AND ctx.session_id = NULLIF((SELECT auth.jwt())->>'session_id', '')::uuid
      LIMIT 1
    ),
    CASE
      -- Compatibility for existing signed-in PapeLemi customers.
      -- Admin/staff accounts must explicitly select an authorized store.
      WHEN (SELECT auth.uid()) IS NOT NULL
        AND NOT papelemi_engine.has_role((SELECT auth.uid()), 'admin'::papelemi_engine.app_role)
        AND NOT papelemi_engine.has_role((SELECT auth.uid()), 'editor'::papelemi_engine.app_role)
      THEN (SELECT s.id FROM public.stores s WHERE s.store_key = 'papelemi' AND s.is_active IS TRUE LIMIT 1)
      ELSE NULL
    END
  );
$$;
CREATE OR REPLACE FUNCTION papelemi_private.has_store_access(_user_id uuid, _store_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, papelemi_engine, pg_temp
AS $$
  SELECT _user_id IS NOT NULL
    AND _user_id = (SELECT auth.uid())
    AND _store_id = papelemi_private.current_store_id()
    AND (
      papelemi_private.has_store_membership(_user_id, _store_id)
      OR (
        _store_id = (SELECT s.id FROM public.stores s WHERE s.store_key = 'papelemi' AND s.is_active IS TRUE LIMIT 1)
        AND NOT papelemi_engine.has_role(_user_id, 'admin'::papelemi_engine.app_role)
        AND NOT papelemi_engine.has_role(_user_id, 'editor'::papelemi_engine.app_role)
      )
    );
$$;
GRANT USAGE ON SCHEMA papelemi_private TO authenticated, service_role;
REVOKE ALL ON FUNCTION papelemi_private.has_store_membership(uuid, uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION papelemi_private.current_store_id() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION papelemi_private.has_store_access(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION papelemi_private.current_store_id() TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION papelemi_private.has_store_access(uuid, uuid) TO authenticated, service_role;

CREATE OR REPLACE FUNCTION papelemi_engine.get_user_stores()
RETURNS TABLE (
  store_id uuid,
  name text,
  logo_url text,
  role text
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, papelemi_engine, pg_temp
AS $$
  SELECT
    s.id AS store_id,
    s.name,
    s.logo_url,
    CASE
      WHEN bool_or(ur.role::text = 'admin') THEN 'admin'
      ELSE 'staff'
    END AS role
  FROM public.user_roles ur
  JOIN public.stores s ON s.store_key = ur.store_key
  WHERE ur.user_id = (SELECT auth.uid())
    AND ur.role::text IN ('admin', 'editor')
    AND s.is_active IS TRUE
  GROUP BY s.id, s.name, s.logo_url
  ORDER BY s.name;
$$;

CREATE OR REPLACE FUNCTION papelemi_engine.set_store_context(_store_id uuid)
RETURNS TABLE (
  store_id uuid,
  name text,
  logo_url text,
  role text
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, papelemi_engine, pg_temp
AS $$
DECLARE
  v_user_id uuid := auth.uid();
  v_session_id uuid := NULLIF(auth.jwt()->>'session_id', '')::uuid;
BEGIN
  IF v_user_id IS NULL OR v_session_id IS NULL THEN
    RAISE EXCEPTION 'Authenticated session required' USING ERRCODE = '28000';
  END IF;

  IF NOT papelemi_private.has_store_membership(v_user_id, _store_id) THEN
    RAISE EXCEPTION 'Store access denied' USING ERRCODE = '42501';
  END IF;

  INSERT INTO papelemi_private.user_store_context (user_id, session_id, store_id)
  VALUES (v_user_id, v_session_id, _store_id)
  ON CONFLICT (user_id, session_id)
  DO UPDATE SET store_id = EXCLUDED.store_id, updated_at = now();

  RETURN QUERY
  SELECT s.store_id, s.name, s.logo_url, s.role
  FROM papelemi_engine.get_user_stores() s
  WHERE s.store_id = _store_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Store context could not be confirmed' USING ERRCODE = '42501';
  END IF;
END;
$$;

CREATE OR REPLACE FUNCTION papelemi_engine.clear_store_context()
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, papelemi_engine, pg_temp
AS $$
DECLARE
  v_user_id uuid := auth.uid();
  v_session_id uuid := NULLIF(auth.jwt()->>'session_id', '')::uuid;
BEGIN
  IF v_user_id IS NOT NULL AND v_session_id IS NOT NULL THEN
    DELETE FROM papelemi_private.user_store_context
    WHERE user_id = v_user_id AND session_id = v_session_id;
  END IF;
END;
$$;

REVOKE ALL ON FUNCTION papelemi_engine.get_user_stores() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION papelemi_engine.set_store_context(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION papelemi_engine.clear_store_context() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION papelemi_engine.get_user_stores() TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION papelemi_engine.set_store_context(uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION papelemi_engine.clear_store_context() TO authenticated, service_role;

COMMENT ON FUNCTION papelemi_engine.get_user_stores() IS
  'Returns active stores where the authenticated user has admin/editor membership.';
COMMENT ON FUNCTION papelemi_engine.set_store_context(uuid) IS
  'Validates and stores the active store for the current Supabase auth session; returns the confirmed store snapshot.';
COMMENT ON FUNCTION papelemi_engine.clear_store_context() IS
  'Clears the active store for the current Supabase auth session.';
COMMENT ON COLUMN public.stores.id IS
  'Canonical UUID used by papelemi_engine.store_id. store_key remains the stable public registry key.';
COMMENT ON COLUMN public.stores.logo_url IS
  'Optional store logo URL returned by get_user_stores().';

CREATE OR REPLACE FUNCTION papelemi_private.enforce_store_context()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, papelemi_engine, pg_temp
AS $$
DECLARE
  v_store_id uuid;
BEGIN
  -- Trusted server jobs and direct database administration bypass the request-scoped guard.
  IF (SELECT auth.role()) = 'service_role' OR session_user IN ('postgres', 'supabase_admin') THEN
    IF TG_OP = 'DELETE' THEN RETURN OLD; END IF;
    RETURN NEW;
  END IF;

  v_store_id := papelemi_private.current_store_id();
  IF v_store_id IS NULL THEN
    RAISE EXCEPTION 'Active store context required' USING ERRCODE = '42501';
  END IF;

  IF TG_OP = 'DELETE' THEN
    IF OLD.store_id IS DISTINCT FROM v_store_id THEN
      RAISE EXCEPTION 'Store context mismatch' USING ERRCODE = '42501';
    END IF;
    RETURN OLD;
  END IF;

  IF NEW.store_id IS DISTINCT FROM v_store_id THEN
    RAISE EXCEPTION 'Store context mismatch' USING ERRCODE = '42501';
  END IF;

  IF TG_OP = 'UPDATE' AND OLD.store_id IS DISTINCT FROM v_store_id THEN
    RAISE EXCEPTION 'Store context mismatch' USING ERRCODE = '42501';
  END IF;

  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION papelemi_private.enforce_store_context() FROM PUBLIC, anon, authenticated, service_role;

COMMENT ON FUNCTION papelemi_private.enforce_store_context() IS
  'Rejects authenticated writes that do not match the active store context, including SECURITY DEFINER write paths.';

DO $$
DECLARE
  v_store_id uuid;
  v_table text;
  v_tables text[] := ARRAY[
    'after_sales_followups',
    'after_sales_rules',
    'blog_posts',
    'catalog_security_approvals',
    'categories',
    'collection_products',
    'collections',
    'combination_pages_registry',
    'contact_migration_audit',
    'cookie_consent_config',
    'cookie_consents',
    'coupon_uses',
    'coupons',
    'customers',
    'data_deletion_requests',
    'editorial_stories',
    'faqs',
    'hero_slides',
    'home_section_audit',
    'home_sections',
    'homepage_blocks',
    'image_processing_jobs',
    'instagram_embed_failures',
    'instagram_feed_embeds',
    'instagram_post_attempts',
    'instagram_posts',
    'instagram_sync_history',
    'kit_products',
    'kits',
    'media_assets',
    'media_audit_runs',
    'media_backup_runs',
    'menu_items',
    'merchant_feed_snapshots',
    'notification_preferences',
    'occasion_landings',
    'occasions',
    'operational_settings',
    'operational_worker_credentials',
    'order_items',
    'order_status_notifications',
    'orders',
    'page_versions',
    'pages',
    'payment_events',
    'pdp_badge_events',
    'pdp_funnel_events',
    'pdp_section_audit',
    'pdp_sections',
    'product_faqs',
    'product_occasions',
    'product_reviews',
    'product_segments',
    'product_slugs',
    'product_tags',
    'product_versions',
    'products',
    'push_subscriptions',
    'redirects',
    'reserved_slugs',
    'review_import_audit',
    'search_audit_log',
    'search_boosts',
    'search_query_log',
    'search_synonyms',
    'security_scan_runs',
    'segments',
    'seo_adaptive_memory',
    'seo_alert_log',
    'seo_causality_registry',
    'seo_check_runs',
    'seo_civilization_snapshots',
    'seo_cluster_memory',
    'seo_cognitive_snapshots',
    'seo_coherence_conflicts',
    'seo_coherence_matrix_snapshots',
    'seo_consciousness_fabric_snapshots',
    'seo_consciousness_memory',
    'seo_consolidation_snapshots',
    'seo_continuum_snapshots',
    'seo_decision_lineage',
    'seo_engine_conflicts',
    'seo_engine_registry',
    'seo_entity_snapshots',
    'seo_execution_log',
    'seo_execution_orchestrator_snapshots',
    'seo_executive_core_snapshots',
    'seo_executive_snapshots',
    'seo_final_governance_snapshots',
    'seo_governance_matrix_snapshots',
    'seo_gsc_snapshots',
    'seo_integrity_grid_snapshots',
    'seo_kernel_snapshots',
    'seo_meta_governance_snapshots',
    'seo_meta_reasoning_snapshots',
    'seo_metric_consistency',
    'seo_metric_lineage',
    'seo_metric_registry',
    'seo_nervous_system_snapshots',
    'seo_nexus_convergence_snapshots',
    'seo_operating_fabric_snapshots',
    'seo_operational_reality_snapshots',
    'seo_operational_snapshots',
    'seo_reasoning_conflicts',
    'seo_reasoning_drift_registry',
    'seo_simulation_runs',
    'seo_snapshots',
    'seo_stability_fabric_snapshots',
    'seo_strategic_reality_snapshots',
    'seo_strategy_alignment_registry',
    'seo_strategy_memory',
    'seo_strategy_simulations',
    'seo_structural_dependencies',
    'seo_submission_log',
    'seo_system_finalization_snapshots',
    'seo_system_health_snapshots',
    'seo_systemic_risk_registry',
    'seo_unified_bus_snapshots',
    'seo_unified_nexus_snapshots',
    'seo_url_status',
    'shipping_audit_logs',
    'shipping_providers',
    'shipping_quote_cache',
    'shipping_quote_rate_limits',
    'shipping_rules',
    'shipping_settings',
    'social_proof_settings',
    'stale_bundle_logs',
    'store_settings',
    'support_messages',
    'support_threads',
    'tags',
    'telemetry_alert_state',
    'testimonials',
    'theme_hubs',
    'tracking_email_log',
    'visitor_pageviews',
    'visitor_sessions',
    'visitors',
    'web_vitals_reports',
    'wishlist_shares',
    'wishlists'
  ];
BEGIN
  SELECT id INTO v_store_id FROM public.stores WHERE store_key = 'papelemi' AND is_active IS TRUE;
  IF v_store_id IS NULL THEN
    RAISE EXCEPTION 'Active PapeLemi store registry row is required before engine tenant backfill';
  END IF;

  FOREACH v_table IN ARRAY v_tables LOOP
    IF to_regclass(format('papelemi_engine.%I', v_table)) IS NULL THEN
      RAISE EXCEPTION 'Expected tenant table papelemi_engine.% is missing', v_table;
    END IF;

    EXECUTE format('ALTER TABLE papelemi_engine.%I ADD COLUMN IF NOT EXISTS store_id uuid', v_table);
    EXECUTE format('UPDATE papelemi_engine.%I SET store_id = $1 WHERE store_id IS NULL', v_table) USING v_store_id;
    EXECUTE format('ALTER TABLE papelemi_engine.%I ALTER COLUMN store_id SET DEFAULT %L::uuid', v_table, v_store_id);
    EXECUTE format('ALTER TABLE papelemi_engine.%I ALTER COLUMN store_id SET NOT NULL', v_table);

    IF NOT EXISTS (
      SELECT 1 FROM pg_constraint
      WHERE conrelid = to_regclass(format('papelemi_engine.%I', v_table))
        AND conname = v_table || '_store_id_fkey'
    ) THEN
      EXECUTE format(
        'ALTER TABLE papelemi_engine.%I ADD CONSTRAINT %I FOREIGN KEY (store_id) REFERENCES public.stores(id) ON UPDATE CASCADE ON DELETE RESTRICT',
        v_table, v_table || '_store_id_fkey'
      );
    END IF;

    EXECUTE format('CREATE INDEX IF NOT EXISTS %I ON papelemi_engine.%I (store_id)', v_table || '_store_id_idx', v_table);
    EXECUTE format('ALTER TABLE papelemi_engine.%I ENABLE ROW LEVEL SECURITY', v_table);
    EXECUTE format('DROP POLICY IF EXISTS store_session_isolation ON papelemi_engine.%I', v_table);
    EXECUTE format(
      'CREATE POLICY store_session_isolation ON papelemi_engine.%I AS RESTRICTIVE FOR ALL TO authenticated USING (papelemi_private.has_store_access(auth.uid(), store_id)) WITH CHECK (papelemi_private.has_store_access(auth.uid(), store_id))',
      v_table
    );
    EXECUTE format('DROP TRIGGER IF EXISTS a_store_session_guard ON papelemi_engine.%I', v_table);
    EXECUTE format(
      'CREATE TRIGGER a_store_session_guard BEFORE INSERT OR UPDATE OR DELETE ON papelemi_engine.%I FOR EACH ROW EXECUTE FUNCTION papelemi_private.enforce_store_context()',
      v_table
    );
  END LOOP;
END $$;




-- Remaining high-value unique keys become store-local while retaining global UUID identities.
ALTER TABLE papelemi_engine.media_assets DROP CONSTRAINT IF EXISTS media_assets_bucket_path_uniq;
ALTER TABLE papelemi_engine.review_import_audit DROP CONSTRAINT IF EXISTS review_import_audit_feedback_id_key;
ALTER TABLE papelemi_engine.notification_preferences DROP CONSTRAINT IF EXISTS notification_preferences_email_key;
ALTER TABLE papelemi_engine.push_subscriptions DROP CONSTRAINT IF EXISTS push_subscriptions_endpoint_key;
ALTER TABLE papelemi_engine.seo_engine_registry DROP CONSTRAINT IF EXISTS seo_engine_registry_engine_key_key;
ALTER TABLE papelemi_engine.seo_metric_registry DROP CONSTRAINT IF EXISTS seo_metric_registry_metric_key_key;
ALTER TABLE papelemi_engine.seo_gsc_snapshots DROP CONSTRAINT IF EXISTS seo_gsc_snapshots_snapshot_date_site_url_page_type_key;
ALTER TABLE papelemi_engine.theme_hubs DROP CONSTRAINT IF EXISTS theme_hubs_slug_key;
ALTER TABLE papelemi_engine.wishlist_shares DROP CONSTRAINT IF EXISTS wishlist_shares_user_id_key;
ALTER TABLE papelemi_engine.wishlists DROP CONSTRAINT IF EXISTS wishlists_user_id_product_id_key;
ALTER TABLE papelemi_engine.shipping_quote_cache DROP CONSTRAINT IF EXISTS shipping_quote_cache_pkey;

CREATE UNIQUE INDEX IF NOT EXISTS media_assets_store_bucket_path_uidx ON papelemi_engine.media_assets(store_id, bucket, storage_path);
CREATE UNIQUE INDEX IF NOT EXISTS review_import_store_feedback_uidx ON papelemi_engine.review_import_audit(store_id, feedback_id);
CREATE UNIQUE INDEX IF NOT EXISTS notification_preferences_store_email_uidx ON papelemi_engine.notification_preferences(store_id, email);
CREATE UNIQUE INDEX IF NOT EXISTS push_subscriptions_store_endpoint_uidx ON papelemi_engine.push_subscriptions(store_id, endpoint);
CREATE UNIQUE INDEX IF NOT EXISTS seo_engine_registry_store_key_uidx ON papelemi_engine.seo_engine_registry(store_id, engine_key);
CREATE UNIQUE INDEX IF NOT EXISTS seo_metric_registry_store_key_uidx ON papelemi_engine.seo_metric_registry(store_id, metric_key);
CREATE UNIQUE INDEX IF NOT EXISTS seo_gsc_snapshots_store_date_site_type_uidx ON papelemi_engine.seo_gsc_snapshots(store_id, snapshot_date, site_url, page_type);
CREATE UNIQUE INDEX IF NOT EXISTS theme_hubs_store_slug_uidx ON papelemi_engine.theme_hubs(store_id, slug);
CREATE UNIQUE INDEX IF NOT EXISTS wishlist_shares_store_user_uidx ON papelemi_engine.wishlist_shares(store_id, user_id);
CREATE UNIQUE INDEX IF NOT EXISTS wishlists_store_user_product_uidx ON papelemi_engine.wishlists(store_id, user_id, product_id);
ALTER TABLE papelemi_engine.shipping_quote_cache ADD CONSTRAINT shipping_quote_cache_pkey PRIMARY KEY (store_id, cache_key);

-- Composite references protect the highest-traffic commercial relationships.
-- Store-local natural keys. IDs remain globally unique, while slugs/codes/settings can repeat per store.
ALTER TABLE papelemi_engine.categories DROP CONSTRAINT IF EXISTS categories_name_key;
ALTER TABLE papelemi_engine.categories DROP CONSTRAINT IF EXISTS categories_slug_key;
ALTER TABLE papelemi_engine.products DROP CONSTRAINT IF EXISTS products_slug_key;
ALTER TABLE papelemi_engine.coupons DROP CONSTRAINT IF EXISTS coupons_code_key;
ALTER TABLE papelemi_engine.orders DROP CONSTRAINT IF EXISTS orders_order_code_key;
ALTER TABLE papelemi_engine.collections DROP CONSTRAINT IF EXISTS collections_slug_key;
ALTER TABLE papelemi_engine.kits DROP CONSTRAINT IF EXISTS kits_slug_key;
ALTER TABLE papelemi_engine.occasions DROP CONSTRAINT IF EXISTS occasions_name_key;
ALTER TABLE papelemi_engine.occasions DROP CONSTRAINT IF EXISTS occasions_slug_key;
ALTER TABLE papelemi_engine.segments DROP CONSTRAINT IF EXISTS segments_slug_key;
ALTER TABLE papelemi_engine.tags DROP CONSTRAINT IF EXISTS tags_slug_key;
ALTER TABLE papelemi_engine.blog_posts DROP CONSTRAINT IF EXISTS blog_posts_slug_key;
ALTER TABLE papelemi_engine.pages DROP CONSTRAINT IF EXISTS pages_slug_key;
ALTER TABLE papelemi_engine.redirects DROP CONSTRAINT IF EXISTS redirects_from_path_key;
ALTER TABLE papelemi_engine.combination_pages_registry DROP CONSTRAINT IF EXISTS combination_pages_registry_path_key;
ALTER TABLE papelemi_engine.home_sections DROP CONSTRAINT IF EXISTS home_sections_section_key_key;
ALTER TABLE papelemi_engine.homepage_blocks DROP CONSTRAINT IF EXISTS homepage_blocks_block_key_key;
ALTER TABLE papelemi_engine.pdp_sections DROP CONSTRAINT IF EXISTS pdp_sections_section_key_key;
ALTER TABLE papelemi_engine.occasion_landings DROP CONSTRAINT IF EXISTS occasion_landings_route_slug_key;
ALTER TABLE papelemi_engine.shipping_providers DROP CONSTRAINT IF EXISTS shipping_providers_provider_code_key;
ALTER TABLE papelemi_engine.store_settings DROP CONSTRAINT IF EXISTS store_settings_key_key;
ALTER TABLE papelemi_engine.shipping_settings DROP CONSTRAINT IF EXISTS shipping_settings_singleton_key;
ALTER TABLE papelemi_engine.operational_settings DROP CONSTRAINT IF EXISTS operational_settings_pkey;
ALTER TABLE papelemi_engine.reserved_slugs DROP CONSTRAINT IF EXISTS reserved_slugs_pkey;

CREATE UNIQUE INDEX IF NOT EXISTS categories_store_name_uidx ON papelemi_engine.categories(store_id, name);
CREATE UNIQUE INDEX IF NOT EXISTS categories_store_slug_uidx ON papelemi_engine.categories(store_id, slug);
CREATE UNIQUE INDEX IF NOT EXISTS products_store_slug_uidx ON papelemi_engine.products(store_id, slug);
CREATE UNIQUE INDEX IF NOT EXISTS coupons_store_code_uidx ON papelemi_engine.coupons(store_id, code);
CREATE UNIQUE INDEX IF NOT EXISTS orders_store_order_code_uidx ON papelemi_engine.orders(store_id, order_code);
CREATE UNIQUE INDEX IF NOT EXISTS collections_store_slug_uidx ON papelemi_engine.collections(store_id, slug);
CREATE UNIQUE INDEX IF NOT EXISTS kits_store_slug_uidx ON papelemi_engine.kits(store_id, slug);
CREATE UNIQUE INDEX IF NOT EXISTS occasions_store_name_uidx ON papelemi_engine.occasions(store_id, name);
CREATE UNIQUE INDEX IF NOT EXISTS occasions_store_slug_uidx ON papelemi_engine.occasions(store_id, slug);
CREATE UNIQUE INDEX IF NOT EXISTS segments_store_slug_uidx ON papelemi_engine.segments(store_id, slug);
CREATE UNIQUE INDEX IF NOT EXISTS tags_store_slug_uidx ON papelemi_engine.tags(store_id, slug);
CREATE UNIQUE INDEX IF NOT EXISTS blog_posts_store_slug_uidx ON papelemi_engine.blog_posts(store_id, slug);
CREATE UNIQUE INDEX IF NOT EXISTS pages_store_slug_uidx ON papelemi_engine.pages(store_id, slug);
CREATE UNIQUE INDEX IF NOT EXISTS redirects_store_from_path_uidx ON papelemi_engine.redirects(store_id, from_path);
CREATE UNIQUE INDEX IF NOT EXISTS combination_pages_store_path_uidx ON papelemi_engine.combination_pages_registry(store_id, path);
CREATE UNIQUE INDEX IF NOT EXISTS home_sections_store_section_key_uidx ON papelemi_engine.home_sections(store_id, section_key);
CREATE UNIQUE INDEX IF NOT EXISTS homepage_blocks_store_block_key_uidx ON papelemi_engine.homepage_blocks(store_id, block_key);
CREATE UNIQUE INDEX IF NOT EXISTS pdp_sections_store_section_key_uidx ON papelemi_engine.pdp_sections(store_id, section_key);
CREATE UNIQUE INDEX IF NOT EXISTS occasion_landings_store_route_slug_uidx ON papelemi_engine.occasion_landings(store_id, route_slug);
CREATE UNIQUE INDEX IF NOT EXISTS shipping_providers_store_code_uidx ON papelemi_engine.shipping_providers(store_id, provider_code);
CREATE UNIQUE INDEX IF NOT EXISTS store_settings_store_key_uidx ON papelemi_engine.store_settings(store_id, key);
CREATE UNIQUE INDEX IF NOT EXISTS shipping_settings_store_singleton_uidx ON papelemi_engine.shipping_settings(store_id, singleton);
ALTER TABLE papelemi_engine.operational_settings ADD CONSTRAINT operational_settings_pkey PRIMARY KEY (store_id, id);
ALTER TABLE papelemi_engine.reserved_slugs ADD CONSTRAINT reserved_slugs_pkey PRIMARY KEY (store_id, slug);


-- Scope the engine's natural keys by store. UUID primary keys remain unchanged.
DROP INDEX IF EXISTS papelemi_engine.product_slugs_slug_key;
DROP INDEX IF EXISTS papelemi_engine.product_slugs_slug_normalized_key;
DROP INDEX IF EXISTS papelemi_engine.categories_external_ref_key;
DROP INDEX IF EXISTS papelemi_engine.products_external_ref_key;
DROP INDEX IF EXISTS papelemi_engine.kits_external_ref_key;
DROP INDEX IF EXISTS papelemi_engine.occasions_external_ref_key;
DROP INDEX IF EXISTS papelemi_engine.tags_external_ref_key;
DROP INDEX IF EXISTS papelemi_engine.customers_email_uniq;
DROP INDEX IF EXISTS papelemi_engine.instagram_posts_shortcode_uniq;
DROP INDEX IF EXISTS papelemi_engine.payment_events_idem_idx;
DROP INDEX IF EXISTS papelemi_engine.search_synonyms_canonical_norm_uq;
DROP INDEX IF EXISTS papelemi_engine.product_slugs_one_primary_per_product;

CREATE UNIQUE INDEX IF NOT EXISTS product_slugs_store_slug_uidx ON papelemi_engine.product_slugs(store_id, slug);
CREATE UNIQUE INDEX IF NOT EXISTS product_slugs_store_slug_normalized_uidx ON papelemi_engine.product_slugs(store_id, slug_normalized);
CREATE UNIQUE INDEX IF NOT EXISTS product_slugs_store_primary_uidx ON papelemi_engine.product_slugs(store_id, product_id) WHERE is_primary;
CREATE UNIQUE INDEX IF NOT EXISTS categories_store_external_ref_uidx ON papelemi_engine.categories(store_id, external_ref);
CREATE UNIQUE INDEX IF NOT EXISTS products_store_external_ref_uidx ON papelemi_engine.products(store_id, external_ref);
CREATE UNIQUE INDEX IF NOT EXISTS kits_store_external_ref_uidx ON papelemi_engine.kits(store_id, external_ref);
CREATE UNIQUE INDEX IF NOT EXISTS occasions_store_external_ref_uidx ON papelemi_engine.occasions(store_id, external_ref);
CREATE UNIQUE INDEX IF NOT EXISTS tags_store_external_ref_uidx ON papelemi_engine.tags(store_id, external_ref);
CREATE UNIQUE INDEX IF NOT EXISTS customers_store_email_uidx ON papelemi_engine.customers(store_id, lower(email)) WHERE email IS NOT NULL;
CREATE UNIQUE INDEX IF NOT EXISTS instagram_posts_store_shortcode_uidx ON papelemi_engine.instagram_posts(store_id, shortcode) WHERE shortcode IS NOT NULL;
CREATE UNIQUE INDEX IF NOT EXISTS payment_events_store_idem_uidx ON papelemi_engine.payment_events(store_id, provider, COALESCE(payment_id, ''), COALESCE(event_id, ''), COALESCE(provider_status, ''));
CREATE UNIQUE INDEX IF NOT EXISTS search_synonyms_store_canonical_uidx ON papelemi_engine.search_synonyms(store_id, papelemi_engine.normalize_search(canonical_term));

CREATE UNIQUE INDEX IF NOT EXISTS engine_categories_store_id_id_uidx ON papelemi_engine.categories(store_id, id);
CREATE UNIQUE INDEX IF NOT EXISTS engine_products_store_id_id_uidx ON papelemi_engine.products(store_id, id);
CREATE UNIQUE INDEX IF NOT EXISTS engine_customers_store_id_id_uidx ON papelemi_engine.customers(store_id, id);
CREATE UNIQUE INDEX IF NOT EXISTS engine_orders_store_id_id_uidx ON papelemi_engine.orders(store_id, id);
CREATE UNIQUE INDEX IF NOT EXISTS engine_collections_store_id_id_uidx ON papelemi_engine.collections(store_id, id);
CREATE UNIQUE INDEX IF NOT EXISTS engine_kits_store_id_id_uidx ON papelemi_engine.kits(store_id, id);
CREATE UNIQUE INDEX IF NOT EXISTS engine_tags_store_id_id_uidx ON papelemi_engine.tags(store_id, id);
CREATE UNIQUE INDEX IF NOT EXISTS engine_segments_store_id_id_uidx ON papelemi_engine.segments(store_id, id);
CREATE UNIQUE INDEX IF NOT EXISTS engine_occasions_store_id_id_uidx ON papelemi_engine.occasions(store_id, id);
CREATE UNIQUE INDEX IF NOT EXISTS engine_faqs_store_id_id_uidx ON papelemi_engine.faqs(store_id, id);
CREATE UNIQUE INDEX IF NOT EXISTS engine_pages_store_id_id_uidx ON papelemi_engine.pages(store_id, id);
CREATE UNIQUE INDEX IF NOT EXISTS engine_support_threads_store_id_id_uidx ON papelemi_engine.support_threads(store_id, id);

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid='papelemi_engine.products'::regclass AND conname='products_store_category_fkey') THEN
    ALTER TABLE papelemi_engine.products ADD CONSTRAINT products_store_category_fkey
      FOREIGN KEY (store_id, category_id) REFERENCES papelemi_engine.categories(store_id, id);
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid='papelemi_engine.orders'::regclass AND conname='orders_store_customer_fkey') THEN
    ALTER TABLE papelemi_engine.orders ADD CONSTRAINT orders_store_customer_fkey
      FOREIGN KEY (store_id, customer_id) REFERENCES papelemi_engine.customers(store_id, id);
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid='papelemi_engine.order_items'::regclass AND conname='order_items_store_order_fkey') THEN
    ALTER TABLE papelemi_engine.order_items ADD CONSTRAINT order_items_store_order_fkey
      FOREIGN KEY (store_id, order_id) REFERENCES papelemi_engine.orders(store_id, id) ON DELETE CASCADE;
  END IF;
END $$;

CREATE OR REPLACE VIEW papelemi_engine.customer_overview
WITH (security_invoker = 'on')
AS
SELECT
  c.id, c.name, c.email, c.phone, c.whatsapp, c.city, c.state, c.status,
  c.tags, c.source, c.notes, c.created_at, c.updated_at,
  COALESCE(o.total_orders, 0::bigint) AS total_orders,
  COALESCE(o.total_spent, 0::numeric) AS total_spent,
  o.last_order_at,
  COALESCE(v.visit_count, 0::bigint) AS visit_count,
  v.last_seen_at,
  c.store_id
FROM papelemi_engine.customers c
LEFT JOIN (
  SELECT store_id, lower(customer_email) AS email, count(*) AS total_orders,
         sum(total) AS total_spent, max(created_at) AS last_order_at
  FROM papelemi_engine.orders
  WHERE customer_email IS NOT NULL
  GROUP BY store_id, lower(customer_email)
) o ON o.store_id = c.store_id AND o.email = lower(c.email)
LEFT JOIN (
  SELECT store_id, customer_id, count(*) AS visit_count, max(last_seen_at) AS last_seen_at
  FROM papelemi_engine.visitors
  WHERE customer_id IS NOT NULL
  GROUP BY store_id, customer_id
) v ON v.store_id = c.store_id AND v.customer_id = c.id;

CREATE OR REPLACE FUNCTION "papelemi_engine"."get_unified_profile"("_kind" "text", "_id" "text") RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET search_path = pg_catalog, papelemi_engine, pg_temp
    AS $$
DECLARE
  v_customer  papelemi_engine.customers%ROWTYPE;
  v_user_email text;
  v_visitor_ids text[] := '{}';
  v_primary   papelemi_engine.visitors%ROWTYPE;
  v_agg       record;
  v_kind      text := lower(coalesce(_kind,''));
  v_store_id  uuid := papelemi_private.current_store_id();
BEGIN
  IF auth.uid() IS NULL OR NOT papelemi_engine.has_role(auth.uid(), 'admin') OR v_store_id IS NULL THEN
    RAISE EXCEPTION 'forbidden' USING ERRCODE = '42501';
  END IF;
  IF _id IS NULL OR length(_id) = 0 THEN
    RAISE EXCEPTION 'missing_id';
  END IF;

  -- Resolver alvo: descobrir customer + visitor_ids associados.
  IF v_kind = 'user' THEN
    SELECT email INTO v_user_email FROM auth.users WHERE id = _id::uuid;
    IF v_user_email IS NOT NULL THEN
      SELECT * INTO v_customer FROM papelemi_engine.customers WHERE store_id = v_store_id AND lower(email) = lower(v_user_email) LIMIT 1;
    END IF;
  ELSIF v_kind = 'customer' THEN
    SELECT * INTO v_customer FROM papelemi_engine.customers WHERE store_id = v_store_id AND id = _id::uuid;
  ELSIF v_kind = 'visitor' THEN
    SELECT * INTO v_primary FROM papelemi_engine.visitors WHERE store_id = v_store_id AND visitor_id = _id LIMIT 1;
    IF v_primary.customer_id IS NOT NULL THEN
      SELECT * INTO v_customer FROM papelemi_engine.customers WHERE store_id = v_store_id AND id = v_primary.customer_id;
    END IF;
  ELSE
    RAISE EXCEPTION 'invalid_kind';
  END IF;

  -- Coletar TODOS os visitor_ids associados (mata a "amnésia").
  IF v_customer.id IS NOT NULL THEN
    SELECT coalesce(array_agg(visitor_id ORDER BY last_seen_at DESC), '{}')
      INTO v_visitor_ids
      FROM papelemi_engine.visitors WHERE store_id = v_store_id AND customer_id = v_customer.id;
  END IF;
  IF v_kind = 'visitor' AND NOT (_id = ANY(v_visitor_ids)) THEN
    v_visitor_ids := array_append(v_visitor_ids, _id);
  END IF;

  -- Visitante "primário" (mais recente) para herdar infra/origem.
  IF v_primary.id IS NULL AND array_length(v_visitor_ids,1) > 0 THEN
    SELECT * INTO v_primary FROM papelemi_engine.visitors
     WHERE store_id = v_store_id AND visitor_id = ANY(v_visitor_ids)
     ORDER BY last_seen_at DESC NULLS LAST LIMIT 1;
  END IF;

  -- Agregados de telemetria somando TODOS os visitor_ids.
  SELECT coalesce(sum(total_pageviews),0)     AS pv,
         coalesce(sum(total_sessions),0)      AS sess,
         coalesce(sum(total_time_seconds),0)  AS tt,
         min(first_seen_at)                   AS first_seen,
         max(last_seen_at)                    AS last_seen
    INTO v_agg
    FROM papelemi_engine.visitors WHERE store_id = v_store_id AND visitor_id = ANY(v_visitor_ids);

  RETURN jsonb_build_object(
    'kind', v_kind,
    'id', _id,
    'visitor_ids', to_jsonb(v_visitor_ids),
    'identity', jsonb_build_object(
      'name',     coalesce(v_customer.name, NULL),
      'email',    coalesce(v_customer.email, v_user_email),
      'whatsapp', coalesce(v_customer.whatsapp, v_primary.whatsapp_phone),
      'phone',    v_customer.phone,
      'customer_id', v_customer.id,
      'is_bot',   v_primary.is_bot,
      'bot_name', v_primary.bot_name,
      'lead_status', v_primary.lead_status,
      'lead_trigger', v_primary.lead_trigger,
      'lead_promoted_at', v_primary.lead_promoted_at,
      'tags', v_customer.tags,
      'status', v_customer.status
    ),
    'infra', jsonb_build_object(
      'ip', v_primary.ip,
      'ip_country', v_primary.ip_country,
      'ip_region',  v_primary.ip_region,
      'ip_city',    v_primary.ip_city,
      'ip_isp',     v_primary.ip_isp,
      'ip_asn',     v_primary.ip_asn,
      'timezone',   coalesce(v_primary.timezone, v_primary.ip_timezone),
      'device_type',  v_primary.device_type,
      'device_brand', v_primary.device_brand,
      'device_model', v_primary.device_model,
      'os_name',      v_primary.os_name,
      'os_version',   v_primary.os_version,
      'browser_name', v_primary.browser_name,
      'browser_version', v_primary.browser_version,
      'language',  v_primary.language,
      'screen_w',  v_primary.screen_w,
      'screen_h',  v_primary.screen_h,
      'lat', coalesce(v_primary.gps_lat, v_primary.ip_lat),
      'lon', coalesce(v_primary.gps_lon, v_primary.ip_lon),
      'gps_accuracy', v_primary.gps_accuracy
    ),
    'commerce', jsonb_build_object(
      'first_referrer',     v_primary.first_referrer,
      'first_landing_path', v_primary.first_landing_path,
      'utm_source',   v_primary.utm_source,
      'utm_medium',   v_primary.utm_medium,
      'utm_campaign', v_primary.utm_campaign,
      'utm_term',     v_primary.utm_term,
      'utm_content',  v_primary.utm_content,
      'source',       v_customer.source,
      'notes',        v_customer.notes
    ),
    'aggregates', jsonb_build_object(
      'total_pageviews',     v_agg.pv,
      'total_sessions',      v_agg.sess,
      'total_time_seconds',  v_agg.tt,
      'first_seen_at',       v_agg.first_seen,
      'last_seen_at',        v_agg.last_seen
    )
  );
END $$;

CREATE OR REPLACE FUNCTION "papelemi_engine"."get_unified_timeline"("_visitor_ids" "text"[], "_limit" integer DEFAULT 500) RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET search_path = pg_catalog, papelemi_engine, pg_temp
    AS $$
DECLARE v_rows jsonb; v_store_id uuid := papelemi_private.current_store_id();
BEGIN
  IF auth.uid() IS NULL OR NOT papelemi_engine.has_role(auth.uid(), 'admin') OR v_store_id IS NULL THEN
    RAISE EXCEPTION 'forbidden';
  END IF;
  IF _visitor_ids IS NULL OR array_length(_visitor_ids,1) IS NULL THEN
    RETURN '[]'::jsonb;
  END IF;
  IF _limit IS NULL OR _limit <= 0 OR _limit > 2000 THEN _limit := 500; END IF;

  SELECT coalesce(jsonb_agg(row_to_json(t) ORDER BY t.visitor_id, t.step_index NULLS LAST, t.viewed_at), '[]'::jsonb)
    INTO v_rows
    FROM (
      SELECT id, visitor_id, session_id, path, title, referrer,
             step_index, from_path, cta_id, event_type,
             time_on_page_seconds, scroll_depth_pct, viewed_at
        FROM papelemi_engine.visitor_pageviews
       WHERE store_id = v_store_id AND visitor_id = ANY(_visitor_ids)
       ORDER BY visitor_id, step_index NULLS LAST, viewed_at
       LIMIT _limit
    ) t;

  RETURN v_rows;
END $$;

CREATE OR REPLACE FUNCTION "papelemi_engine"."apply_default_weight"("_default_kg" numeric DEFAULT 0.150) RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET search_path = pg_catalog, papelemi_engine, pg_temp
    AS $$
DECLARE
  v_caller uuid := auth.uid();
  v_updated int;
  v_store_id uuid := papelemi_private.current_store_id();
BEGIN
  IF v_caller IS NULL OR v_store_id IS NULL THEN
    RAISE EXCEPTION 'Não autenticado' USING ERRCODE = '28000';
  END IF;
  IF NOT papelemi_engine.has_role(v_caller, 'admin') THEN
    RAISE EXCEPTION 'Apenas administradores podem executar esta operação';
  END IF;
  IF _default_kg IS NULL OR _default_kg <= 0 OR _default_kg > 30 THEN
    RAISE EXCEPTION 'Peso padrão inválido (use entre 0.001 e 30 kg)';
  END IF;

  UPDATE papelemi_engine.products
     SET weight = _default_kg, updated_at = now()
   WHERE store_id = v_store_id AND is_active = true
     AND (weight IS NULL OR weight = 0);

  GET DIAGNOSTICS v_updated = ROW_COUNT;

  RETURN jsonb_build_object('success', true, 'updated', v_updated, 'default_kg', _default_kg);
END;
$$;

CREATE OR REPLACE FUNCTION "papelemi_engine"."check_resend_email_cooldown"("_order_id" "uuid") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET search_path = pg_catalog, papelemi_engine, pg_temp
    AS $$
DECLARE
  v_caller uuid := auth.uid();
  v_store_id uuid := papelemi_private.current_store_id();
  v_last  timestamptz;
  v_count int;
  v_cooldown_seconds int := 60;
  v_hourly_limit int := 10;
  v_remaining int;
BEGIN
  IF v_caller IS NULL OR v_store_id IS NULL THEN
    RAISE EXCEPTION 'Não autenticado' USING ERRCODE = '28000';
  END IF;
  IF NOT papelemi_engine.has_role(v_caller, 'admin') THEN
    RAISE EXCEPTION 'Apenas administradores podem reenviar e-mails';
  END IF;

  SELECT max(created_at) INTO v_last
    FROM papelemi_engine.tracking_email_log
   WHERE store_id = v_store_id AND order_id = _order_id
     AND email_type = 'resend_status';

  IF v_last IS NOT NULL AND v_last > now() - make_interval(secs => v_cooldown_seconds) THEN
    v_remaining := v_cooldown_seconds - extract(epoch FROM (now() - v_last))::int;
    RAISE EXCEPTION 'Aguarde % segundos antes de reenviar este e-mail.', GREATEST(v_remaining,1)
      USING ERRCODE = '23505', HINT = 'cooldown';
  END IF;

  SELECT count(*) INTO v_count
    FROM papelemi_engine.tracking_email_log
   WHERE store_id = v_store_id AND triggered_by = v_caller
     AND email_type = 'resend_status'
     AND created_at > now() - interval '1 hour';

  IF v_count >= v_hourly_limit THEN
    RAISE EXCEPTION 'Limite de % reenvios por hora atingido. Tente mais tarde.', v_hourly_limit
      USING ERRCODE = '23505', HINT = 'rate_limited';
  END IF;

  RETURN jsonb_build_object('ok', true, 'cooldown_seconds', v_cooldown_seconds, 'hourly_limit', v_hourly_limit);
END;
$$;

CREATE OR REPLACE FUNCTION "papelemi_engine"."retry_image_processing_job"("_id" "uuid") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET search_path = pg_catalog, papelemi_engine, pg_temp
    AS $$ BEGIN IF NOT (papelemi_engine.has_role(auth.uid(),'admin') OR papelemi_engine.has_role(auth.uid(),'editor')) THEN RAISE EXCEPTION 'Access denied' USING ERRCODE='42501'; END IF; UPDATE papelemi_engine.image_processing_jobs SET status='pending',attempts=0,error=NULL,processed_at=NULL WHERE id=_id AND store_id=papelemi_private.current_store_id() AND status IN ('error','retry'); IF NOT FOUND THEN RAISE EXCEPTION 'Job is not eligible for retry'; END IF; END; $$;

CREATE OR REPLACE FUNCTION "papelemi_engine"."save_product_full"("_payload" "jsonb") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET search_path = pg_catalog, papelemi_engine, pg_temp
    AS $$
DECLARE
  v_uid          uuid := auth.uid();
  v_is_admin     boolean;
  v_is_editor    boolean;
  v_id           uuid;
  v_store_id     uuid := NULLIF(_payload->>'store_id','')::uuid;
  v_expected     timestamptz;
  v_product      jsonb := coalesce(_payload->'product', '{}'::jsonb);
  v_occ_ids      uuid[] := COALESCE(ARRAY(SELECT (jsonb_array_elements_text(coalesce(_payload->'occasion_ids','[]'::jsonb)))::uuid), '{}'::uuid[]);
  v_tag_ids      uuid[] := COALESCE(ARRAY(SELECT (jsonb_array_elements_text(coalesce(_payload->'tag_ids','[]'::jsonb)))::uuid), '{}'::uuid[]);
  v_seg_ids      uuid[] := COALESCE(ARRAY(SELECT (jsonb_array_elements_text(coalesce(_payload->'segment_ids','[]'::jsonb)))::uuid), '{}'::uuid[]);
  v_row          papelemi_engine.products%ROWTYPE;
  v_req_ship     boolean;
  v_weight       numeric;
  v_len          numeric;
  v_wid          numeric;
  v_hei          numeric;
  v_pers_opts    jsonb;
BEGIN
  IF v_uid IS NULL THEN RAISE EXCEPTION 'forbidden' USING ERRCODE = '42501'; END IF;
  v_is_admin  := papelemi_engine.has_role(v_uid, 'admin');
  v_is_editor := papelemi_engine.has_role(v_uid, 'editor');
  IF NOT (v_is_admin OR v_is_editor) OR v_store_id IS NULL OR v_store_id IS DISTINCT FROM papelemi_private.current_store_id() OR NOT papelemi_private.has_store_membership(v_uid, v_store_id) THEN RAISE EXCEPTION 'forbidden' USING ERRCODE = '42501'; END IF;

  IF coalesce(length(v_product->>'name'),0) = 0 THEN RAISE EXCEPTION 'Nome obrigatório' USING ERRCODE = '23514'; END IF;
  IF coalesce(length(v_product->>'slug'),0) = 0 THEN RAISE EXCEPTION 'Slug obrigatório' USING ERRCODE = '23514'; END IF;
  IF (v_product->>'price') IS NULL OR (v_product->>'price')::numeric < 0 THEN RAISE EXCEPTION 'Preço inválido' USING ERRCODE = '23514'; END IF;

  v_req_ship := COALESCE((v_product->>'requires_shipping')::boolean, true);
  v_weight   := NULLIF(v_product->>'weight','')::numeric;
  v_len      := NULLIF(v_product->>'length_cm','')::numeric;
  v_wid      := NULLIF(v_product->>'width_cm','')::numeric;
  v_hei      := NULLIF(v_product->>'height_cm','')::numeric;

  v_pers_opts := CASE
    WHEN jsonb_typeof(v_product->'personalization_options') = 'array'
      THEN v_product->'personalization_options'
    ELSE '[]'::jsonb
  END;

  IF v_req_ship THEN
    IF v_weight IS NULL OR v_weight <= 0
       OR v_len IS NULL OR v_len <= 0
       OR v_wid IS NULL OR v_wid <= 0
       OR v_hei IS NULL OR v_hei <= 0 THEN
      RAISE EXCEPTION 'Produtos com entrega física exigem peso e dimensões (>0)'
        USING ERRCODE = '23514', HINT = 'requires_shipping_dims';
    END IF;
  END IF;

  v_id       := NULLIF(_payload->>'id','')::uuid;
  v_expected := NULLIF(_payload->>'expected_updated_at','')::timestamptz;

  IF v_id IS NULL THEN
    INSERT INTO papelemi_engine.products (
      store_id, name, slug, description, long_description, price, original_price,
      min_quantity, pix_discount, production_days, weight, category_id,
      badge, rating, images, features, keywords, is_active,
      personalization_enabled, personalization_label, personalization_placeholder,
      personalization_options,
      google_product_category, editorial_content, featured_weight, production_speed,
      pdp_badge_override, show_quick_summary, show_min_quantity,
      length_cm, width_cm, height_cm, requires_shipping,
      external_ref
    ) VALUES (
      v_store_id, v_product->>'name',
      v_product->>'slug',
      NULLIF(v_product->>'description',''),
      NULLIF(v_product->>'long_description',''),
      (v_product->>'price')::numeric,
      NULLIF(v_product->>'original_price','')::numeric,
      COALESCE((v_product->>'min_quantity')::int, 1),
      COALESCE((v_product->>'pix_discount')::int, 7),
      COALESCE((v_product->>'production_days')::int, 7),
      v_weight,
      NULLIF(v_product->>'category_id','')::uuid,
      NULLIF(v_product->>'badge',''),
      COALESCE((v_product->>'rating')::numeric, 5.0),
      COALESCE(ARRAY(SELECT jsonb_array_elements_text(v_product->'images')), '{}'::text[]),
      COALESCE(ARRAY(SELECT jsonb_array_elements_text(v_product->'features')), '{}'::text[]),
      COALESCE(ARRAY(SELECT jsonb_array_elements_text(v_product->'keywords')), '{}'::text[]),
      COALESCE((v_product->>'is_active')::boolean, true),
      COALESCE((v_product->>'personalization_enabled')::boolean, true),
      NULLIF(v_product->>'personalization_label',''),
      NULLIF(v_product->>'personalization_placeholder',''),
      v_pers_opts,
      NULLIF(v_product->>'google_product_category',''),
      NULLIF(v_product->>'editorial_content',''),
      COALESCE((v_product->>'featured_weight')::int, 0),
      NULLIF(v_product->>'production_speed',''),
      CASE WHEN v_product ? 'pdp_badge_override' AND v_product->'pdp_badge_override' <> 'null'::jsonb
           THEN v_product->'pdp_badge_override' ELSE NULL END,
      COALESCE((v_product->>'show_quick_summary')::boolean, false),
      COALESCE((v_product->>'show_min_quantity')::boolean, false),
      v_len,
      v_wid,
      v_hei,
      v_req_ship,
      ''
    )
    RETURNING * INTO v_row;
  ELSE
    IF v_expected IS NULL THEN RAISE EXCEPTION 'expected_updated_at obrigatório em update' USING ERRCODE = '23514'; END IF;

    UPDATE papelemi_engine.products SET
      name                          = v_product->>'name',
      slug                          = v_product->>'slug',
      description                   = NULLIF(v_product->>'description',''),
      long_description              = NULLIF(v_product->>'long_description',''),
      price                         = (v_product->>'price')::numeric,
      original_price                = NULLIF(v_product->>'original_price','')::numeric,
      min_quantity                  = COALESCE((v_product->>'min_quantity')::int, 1),
      pix_discount                  = COALESCE((v_product->>'pix_discount')::int, 7),
      production_days               = COALESCE((v_product->>'production_days')::int, 7),
      weight                        = v_weight,
      category_id                   = NULLIF(v_product->>'category_id','')::uuid,
      badge                         = NULLIF(v_product->>'badge',''),
      rating                        = COALESCE((v_product->>'rating')::numeric, 5.0),
      images                        = COALESCE(ARRAY(SELECT jsonb_array_elements_text(v_product->'images')), '{}'::text[]),
      features                      = COALESCE(ARRAY(SELECT jsonb_array_elements_text(v_product->'features')), '{}'::text[]),
      keywords                      = COALESCE(ARRAY(SELECT jsonb_array_elements_text(v_product->'keywords')), '{}'::text[]),
      is_active                     = COALESCE((v_product->>'is_active')::boolean, true),
      personalization_enabled       = COALESCE((v_product->>'personalization_enabled')::boolean, true),
      personalization_label         = NULLIF(v_product->>'personalization_label',''),
      personalization_placeholder   = NULLIF(v_product->>'personalization_placeholder',''),
      personalization_options       = v_pers_opts,
      google_product_category       = NULLIF(v_product->>'google_product_category',''),
      editorial_content             = NULLIF(v_product->>'editorial_content',''),
      featured_weight               = COALESCE((v_product->>'featured_weight')::int, 0),
      production_speed              = NULLIF(v_product->>'production_speed',''),
      pdp_badge_override            = CASE WHEN v_product ? 'pdp_badge_override' AND v_product->'pdp_badge_override' <> 'null'::jsonb
                                            THEN v_product->'pdp_badge_override' ELSE NULL END,
      show_quick_summary            = COALESCE((v_product->>'show_quick_summary')::boolean, false),
      show_min_quantity             = COALESCE((v_product->>'show_min_quantity')::boolean, false),
      length_cm                     = v_len,
      width_cm                      = v_wid,
      height_cm                     = v_hei,
      requires_shipping             = v_req_ship
    WHERE id = v_id
      AND store_id = v_store_id
      AND updated_at = v_expected
    RETURNING * INTO v_row;

    IF NOT FOUND THEN
      IF NOT EXISTS (SELECT 1 FROM papelemi_engine.products WHERE id = v_id AND store_id = v_store_id) THEN
        RAISE EXCEPTION 'Produto não encontrado' USING ERRCODE = '23503';
      END IF;
      RAISE EXCEPTION 'stale_version' USING ERRCODE = '40001', HINT = 'stale_version';
    END IF;
  END IF;

  DELETE FROM papelemi_engine.product_occasions WHERE store_id = v_store_id AND product_id = v_row.id AND NOT (occasion_id = ANY(v_occ_ids));
  INSERT INTO papelemi_engine.product_occasions (store_id, product_id, occasion_id)
  SELECT v_store_id, v_row.id, x FROM unnest(v_occ_ids) x ON CONFLICT (product_id, occasion_id) DO NOTHING;

  DELETE FROM papelemi_engine.product_tags WHERE store_id = v_store_id AND product_id = v_row.id AND NOT (tag_id = ANY(v_tag_ids));
  INSERT INTO papelemi_engine.product_tags (store_id, product_id, tag_id)
  SELECT v_store_id, v_row.id, x FROM unnest(v_tag_ids) x ON CONFLICT (product_id, tag_id) DO NOTHING;

  DELETE FROM papelemi_engine.product_segments WHERE store_id = v_store_id AND product_id = v_row.id AND NOT (segment_id = ANY(v_seg_ids));
  INSERT INTO papelemi_engine.product_segments (store_id, product_id, segment_id)
  SELECT v_store_id, v_row.id, x FROM unnest(v_seg_ids) x ON CONFLICT (product_id, segment_id) DO NOTHING;

  RETURN jsonb_build_object('id', v_row.id, 'slug', v_row.slug, 'updated_at', v_row.updated_at, 'row', to_jsonb(v_row));
END;
$$;

NOTIFY pgrst, 'reload schema';


-- Store-aware trigger and RPC implementations used by the R14.2 admin paths.

CREATE OR REPLACE FUNCTION "papelemi_engine"."track_product_version"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET search_path = pg_catalog, papelemi_engine, pg_temp
    AS $$
DECLARE
  v_next    integer;
  v_old     jsonb := CASE WHEN TG_OP = 'UPDATE' THEN to_jsonb(OLD) ELSE '{}'::jsonb END;
  v_new     jsonb := to_jsonb(NEW);
  v_changed jsonb;
  v_email   text;
BEGIN
  SELECT COALESCE(MAX(version), 0) + 1 INTO v_next
  FROM papelemi_engine.product_versions WHERE store_id = NEW.store_id AND product_id = NEW.id;

  SELECT COALESCE(jsonb_agg(k.key), '[]'::jsonb) INTO v_changed
  FROM jsonb_each(v_new) k
  WHERE k.key NOT IN ('updated_at', 'search_text')
    AND (v_old->k.key) IS DISTINCT FROM k.value;

  IF TG_OP = 'UPDATE' AND jsonb_array_length(v_changed) = 0 THEN
    RETURN NULL;
  END IF;

  SELECT email INTO v_email FROM papelemi_engine.profiles WHERE id = auth.uid();

  INSERT INTO papelemi_engine.product_versions (store_id, product_id, version, operation, snapshot, changed_fields, actor_id, actor_email)
  VALUES (NEW.store_id, NEW.id, v_next, lower(TG_OP), v_new, v_changed, auth.uid(), v_email);

  DELETE FROM papelemi_engine.product_versions pv
  WHERE pv.store_id = NEW.store_id AND pv.product_id = NEW.id
    AND pv.version <= v_next - 50;

  RETURN NULL;
END;
$$;

CREATE OR REPLACE FUNCTION "papelemi_engine"."sync_product_slugs_from_products"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET search_path = pg_catalog, papelemi_engine, pg_temp
    AS $$
DECLARE
  v_norm     text;
  v_old_norm text;
  v_owner    uuid;
BEGIN
  IF NEW.slug IS NULL THEN RETURN NEW; END IF;
  v_norm := papelemi_engine.normalize_slug(NEW.slug);

  IF TG_OP = 'INSERT' THEN
    -- Verifica posse antes de inserir
    SELECT product_id INTO v_owner FROM papelemi_engine.product_slugs
      WHERE store_id = NEW.store_id AND slug_normalized = v_norm LIMIT 1;
    IF v_owner IS NOT NULL AND v_owner <> NEW.id THEN
      RAISE EXCEPTION 'Slug "%" já pertence a outro produto (%).', v_norm, v_owner
        USING ERRCODE = '23505';
    END IF;
    IF v_owner IS NULL THEN
      INSERT INTO papelemi_engine.product_slugs (store_id, product_id, slug, slug_normalized, is_primary, source)
      VALUES (NEW.store_id, NEW.id, NEW.slug, v_norm, true, 'legacy');
    END IF;
    RETURN NEW;
  END IF;

  -- UPDATE
  IF OLD.slug IS NOT DISTINCT FROM NEW.slug THEN
    RETURN NEW;
  END IF;

  v_old_norm := papelemi_engine.normalize_slug(OLD.slug);

  -- Verifica se novo slug já existe e pertence a outro produto
  SELECT product_id INTO v_owner FROM papelemi_engine.product_slugs
    WHERE store_id = NEW.store_id AND slug_normalized = v_norm LIMIT 1;
  IF v_owner IS NOT NULL AND v_owner <> NEW.id THEN
    RAISE EXCEPTION 'Slug "%" já pertence a outro produto (%). Renomeação bloqueada.', v_norm, v_owner
      USING ERRCODE = '23505';
  END IF;

  -- 1) Desmarcar primários antigos deste produto PRIMEIRO
  UPDATE papelemi_engine.product_slugs
     SET is_primary = false, updated_at = now()
   WHERE store_id = NEW.store_id AND product_id = NEW.id AND is_primary;

  -- 2) Promover/inserir o novo como primário
  IF v_owner = NEW.id THEN
    UPDATE papelemi_engine.product_slugs
       SET is_primary = true, is_active = true, updated_at = now()
     WHERE store_id = NEW.store_id AND slug_normalized = v_norm AND product_id = NEW.id;
  ELSE
    INSERT INTO papelemi_engine.product_slugs (store_id, product_id, slug, slug_normalized, is_primary, source)
    VALUES (NEW.store_id, NEW.id, NEW.slug, v_norm, true, 'rename');
  END IF;

  -- 3) Garante slug antigo permaneça como alias ativo (histórico)
  UPDATE papelemi_engine.product_slugs
     SET is_active = true, updated_at = now()
   WHERE store_id = NEW.store_id AND product_id = NEW.id
     AND slug_normalized = v_old_norm
     AND slug_normalized <> v_norm;

  RETURN NEW;
END $$;

CREATE OR REPLACE FUNCTION "papelemi_engine"."auto_create_redirect_on_slug_change"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET search_path = pg_catalog, papelemi_engine, pg_temp
    AS $$
DECLARE
  v_prefix text;
  v_from text;
  v_to text;
BEGIN
  IF OLD.slug IS NULL OR NEW.slug IS NULL OR OLD.slug = NEW.slug THEN
    RETURN NEW;
  END IF;

  -- Fase 4.1: products migrou para namespace canônico /produto (singular).
  -- Demais taxonomias mantêm seus prefixos atuais.
  v_prefix := CASE TG_TABLE_NAME
    WHEN 'products'   THEN '/produto/'
    WHEN 'categories' THEN '/categoria/'
    WHEN 'tags'       THEN '/tag/'
    WHEN 'occasions'  THEN '/ocasiao/'
    WHEN 'segments'   THEN '/segmento/'
    ELSE NULL
  END;

  IF v_prefix IS NULL THEN
    RETURN NEW;
  END IF;

  v_from := v_prefix || OLD.slug;
  v_to   := v_prefix || NEW.slug;

  INSERT INTO papelemi_engine.redirects (store_id, from_path, to_path, status_code, is_active, notes)
  VALUES (NEW.store_id, v_from, v_to, 301, true, 'Auto-gerado: slug alterado em ' || TG_TABLE_NAME)
  ON CONFLICT DO NOTHING;

  -- Flatten: se algum redirect antigo apontava para o slug que acabou de mudar,
  -- repassa o destino para o novo, evitando cadeias A→B→C.
  UPDATE papelemi_engine.redirects SET to_path = v_to, updated_at = now()
   WHERE store_id = NEW.store_id AND to_path = v_from AND is_active = true;

  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION "papelemi_engine"."audit_home_sections"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET search_path = pg_catalog, papelemi_engine, pg_temp
    AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_email text;
BEGIN
  IF v_uid IS NOT NULL THEN
    SELECT email INTO v_email FROM papelemi_engine.profiles WHERE id = v_uid;
  END IF;

  IF TG_OP = 'INSERT' THEN
    INSERT INTO papelemi_engine.home_section_audit (store_id, section_key, action, old_value, new_value, changed_by, changed_by_email)
    VALUES (NEW.store_id, NEW.section_key, 'created', NULL,
            jsonb_build_object('is_visible', NEW.is_visible, 'position', NEW.position, 'label', NEW.label),
            v_uid, v_email);
    RETURN NEW;
  END IF;

  IF TG_OP = 'DELETE' THEN
    INSERT INTO papelemi_engine.home_section_audit (store_id, section_key, action, old_value, new_value, changed_by, changed_by_email)
    VALUES (OLD.store_id, OLD.section_key, 'deleted',
            jsonb_build_object('is_visible', OLD.is_visible, 'position', OLD.position, 'label', OLD.label),
            NULL, v_uid, v_email);
    RETURN OLD;
  END IF;

  -- UPDATE
  IF NEW.is_visible IS DISTINCT FROM OLD.is_visible THEN
    INSERT INTO papelemi_engine.home_section_audit (store_id, section_key, action, old_value, new_value, changed_by, changed_by_email)
    VALUES (NEW.store_id, NEW.section_key, 'visibility_changed',
            jsonb_build_object('is_visible', OLD.is_visible),
            jsonb_build_object('is_visible', NEW.is_visible),
            v_uid, v_email);
  END IF;

  IF NEW.position IS DISTINCT FROM OLD.position THEN
    INSERT INTO papelemi_engine.home_section_audit (store_id, section_key, action, old_value, new_value, changed_by, changed_by_email)
    VALUES (NEW.store_id, NEW.section_key, 'reordered',
            jsonb_build_object('position', OLD.position),
            jsonb_build_object('position', NEW.position),
            v_uid, v_email);
  END IF;

  IF NEW.label IS DISTINCT FROM OLD.label
     OR NEW.description IS DISTINCT FROM OLD.description
     OR NEW.editable_props IS DISTINCT FROM OLD.editable_props THEN
    INSERT INTO papelemi_engine.home_section_audit (store_id, section_key, action, old_value, new_value, changed_by, changed_by_email)
    VALUES (NEW.store_id, NEW.section_key, 'edited',
            jsonb_build_object('label', OLD.label, 'description', OLD.description, 'editable_props', OLD.editable_props),
            jsonb_build_object('label', NEW.label, 'description', NEW.description, 'editable_props', NEW.editable_props),
            v_uid, v_email);
  END IF;

  RETURN NEW;
END $$;

CREATE OR REPLACE FUNCTION "papelemi_engine"."audit_pdp_sections"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET search_path = pg_catalog, papelemi_engine, pg_temp
    AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_email text;
BEGIN
  IF v_uid IS NOT NULL THEN
    SELECT email INTO v_email FROM papelemi_engine.profiles WHERE id = v_uid;
  END IF;

  IF TG_OP = 'INSERT' THEN
    INSERT INTO papelemi_engine.pdp_section_audit (store_id, section_key, action, new_value, changed_by, changed_by_email)
    VALUES (NEW.store_id, NEW.section_key, 'created',
            jsonb_build_object('is_visible', NEW.is_visible, 'position', NEW.position, 'label', NEW.label),
            v_uid, v_email);
    RETURN NEW;
  END IF;

  IF TG_OP = 'DELETE' THEN
    INSERT INTO papelemi_engine.pdp_section_audit (store_id, section_key, action, old_value, changed_by, changed_by_email)
    VALUES (OLD.store_id, OLD.section_key, 'deleted',
            jsonb_build_object('is_visible', OLD.is_visible, 'position', OLD.position, 'label', OLD.label),
            v_uid, v_email);
    RETURN OLD;
  END IF;

  IF NEW.is_visible IS DISTINCT FROM OLD.is_visible THEN
    INSERT INTO papelemi_engine.pdp_section_audit (store_id, section_key, action, old_value, new_value, changed_by, changed_by_email)
    VALUES (NEW.store_id, NEW.section_key, 'visibility_changed',
            jsonb_build_object('is_visible', OLD.is_visible),
            jsonb_build_object('is_visible', NEW.is_visible),
            v_uid, v_email);
  END IF;

  IF NEW.position IS DISTINCT FROM OLD.position THEN
    INSERT INTO papelemi_engine.pdp_section_audit (store_id, section_key, action, old_value, new_value, changed_by, changed_by_email)
    VALUES (NEW.store_id, NEW.section_key, 'reordered',
            jsonb_build_object('position', OLD.position),
            jsonb_build_object('position', NEW.position),
            v_uid, v_email);
  END IF;

  IF NEW.label IS DISTINCT FROM OLD.label
     OR NEW.description IS DISTINCT FROM OLD.description
     OR NEW.editable_props IS DISTINCT FROM OLD.editable_props THEN
    INSERT INTO papelemi_engine.pdp_section_audit (store_id, section_key, action, old_value, new_value, changed_by, changed_by_email)
    VALUES (NEW.store_id, NEW.section_key, 'edited',
            jsonb_build_object('label', OLD.label, 'description', OLD.description, 'editable_props', OLD.editable_props),
            jsonb_build_object('label', NEW.label, 'description', NEW.description, 'editable_props', NEW.editable_props),
            v_uid, v_email);
  END IF;

  RETURN NEW;
END $$;

CREATE OR REPLACE FUNCTION "papelemi_engine"."mark_sitemap_dirty"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET search_path = pg_catalog, papelemi_engine, pg_temp
    AS $$
DECLARE v_store_id uuid := papelemi_private.current_store_id();
BEGIN
  IF v_store_id IS NULL THEN RETURN NULL; END IF;
  INSERT INTO papelemi_engine.store_settings (store_id, key, value, updated_at)
  VALUES (
    v_store_id, 'sitemap_dirty',
    jsonb_build_object('dirty', true, 'marked_at', now(), 'source', TG_TABLE_NAME),
    now()
  )
  ON CONFLICT (store_id, key) DO UPDATE
    SET value = jsonb_build_object('dirty', true, 'marked_at', now(), 'source', TG_TABLE_NAME),
        updated_at = now();
  RETURN NULL;
END;
$$;

CREATE OR REPLACE FUNCTION "papelemi_engine"."bump_search_cache_version"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET search_path = pg_catalog, papelemi_engine, pg_temp
    AS $$
DECLARE v_store_id uuid := papelemi_private.current_store_id();
BEGIN
  IF v_store_id IS NULL THEN RETURN NULL; END IF;
  INSERT INTO papelemi_engine.store_settings (store_id, key, value, updated_at)
  VALUES (v_store_id, 'search_cache_version', jsonb_build_object('version', extract(epoch from now())::bigint, 'source', TG_TABLE_NAME), now())
  ON CONFLICT (store_id, key) DO UPDATE
    SET value = jsonb_build_object('version', extract(epoch from now())::bigint, 'source', TG_TABLE_NAME),
        updated_at = now();
  RETURN NULL;
END;
$$;

CREATE OR REPLACE FUNCTION "papelemi_engine"."revert_product_version"("_version_id" "uuid", "_fields" "text"[] DEFAULT NULL::"text"[]) RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET search_path = pg_catalog, papelemi_engine, pg_temp
    AS $$
DECLARE
  v_uid  uuid := auth.uid();
  v_store_id uuid := papelemi_private.current_store_id();
  v_row  papelemi_engine.product_versions%ROWTYPE;
  v_snap jsonb;
  v_curr jsonb;
  v_key  text;
BEGIN
  IF v_uid IS NULL OR v_store_id IS NULL OR NOT (papelemi_engine.has_role(v_uid,'admin') OR papelemi_engine.has_role(v_uid,'editor')) THEN
    RAISE EXCEPTION 'forbidden' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_row FROM papelemi_engine.product_versions WHERE store_id = v_store_id AND id = _version_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Versão não encontrada' USING ERRCODE = 'P0002'; END IF;

  SELECT to_jsonb(p) INTO v_curr FROM papelemi_engine.products p WHERE p.store_id = v_store_id AND p.id = v_row.product_id;
  IF v_curr IS NULL THEN RAISE EXCEPTION 'Produto não encontrado' USING ERRCODE = 'P0002'; END IF;

  v_snap := v_curr;
  FOR v_key IN SELECT jsonb_object_keys(v_row.snapshot) LOOP
    IF v_key IN ('id','created_at','updated_at','search_text') THEN CONTINUE; END IF;
    IF _fields IS NOT NULL AND NOT (v_key = ANY(_fields)) THEN CONTINUE; END IF;
    v_snap := jsonb_set(v_snap, ARRAY[v_key], v_row.snapshot->v_key);
  END LOOP;

  UPDATE papelemi_engine.products SET
    name = v_snap->>'name',
    slug = v_snap->>'slug',
    description = v_snap->>'description',
    price = NULLIF(v_snap->>'price','')::numeric,
    images = ARRAY(SELECT jsonb_array_elements_text(COALESCE(v_snap->'images','[]'::jsonb))),
    is_active = COALESCE((v_snap->>'is_active')::boolean, is_active),
    category_id = NULLIF(v_snap->>'category_id','')::uuid,
    updated_at = now()
  WHERE id = v_row.product_id AND store_id = v_store_id;

  RETURN jsonb_build_object('ok', true, 'product_id', v_row.product_id, 'from_version', v_row.version);
END;
$$;

CREATE OR REPLACE FUNCTION "papelemi_engine"."mark_visitor_as_lead"("_visitor_id" "uuid", "_trigger" "text") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET search_path = pg_catalog, papelemi_engine, pg_temp
    AS $$
DECLARE v_row papelemi_engine.visitors%ROWTYPE; v_store_id uuid := papelemi_private.current_store_id();
BEGIN
  IF _visitor_id IS NULL THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'missing_visitor_id');
  END IF;

  SELECT * INTO v_row FROM papelemi_engine.visitors WHERE store_id = v_store_id AND visitor_id::text = _visitor_id::text;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'visitor_not_found');
  END IF;
  IF v_row.is_bot THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'bot_ignored');
  END IF;

  -- Idempotência: já é lead/customer => no-op.
  IF v_row.lead_status IN ('customer','lead') THEN
    RETURN jsonb_build_object('ok', true, 'noop', true, 'status', v_row.lead_status);
  END IF;

  -- Janela de cooldown: se foi marcado nos últimos 30s pelo mesmo trigger, no-op silencioso.
  IF v_row.lead_promoted_at IS NOT NULL
     AND v_row.lead_promoted_at > now() - interval '30 seconds'
     AND coalesce(v_row.lead_trigger,'') = coalesce(_trigger,'') THEN
    RETURN jsonb_build_object('ok', true, 'noop', true, 'reason', 'cooldown');
  END IF;

  UPDATE papelemi_engine.visitors
     SET lead_status = 'lead',
         lead_promoted_at = COALESCE(lead_promoted_at, now()),
         lead_trigger = COALESCE(_trigger, 'unknown')
   WHERE store_id = v_store_id AND visitor_id::text = _visitor_id::text;

  RETURN jsonb_build_object('ok', true, 'status', 'lead', 'trigger', _trigger);
END $$;

CREATE OR REPLACE FUNCTION "papelemi_engine"."migrate_customer_to_user_link"("_customer_id" "uuid", "_user_id" "uuid") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET search_path = pg_catalog, papelemi_engine, pg_temp
    AS $$
DECLARE
  v_caller uuid := auth.uid();
  v_email  text;
  v_store_id uuid := papelemi_private.current_store_id();
BEGIN
  IF v_caller IS NULL OR v_store_id IS NULL OR NOT papelemi_engine.has_role(v_caller,'admin') THEN
    RAISE EXCEPTION 'forbidden';
  END IF;
  SELECT email INTO v_email FROM papelemi_engine.profiles WHERE id = _user_id;
  IF v_email IS NULL THEN RAISE EXCEPTION 'usuário sem e-mail'; END IF;

  UPDATE papelemi_engine.customers SET email = v_email, updated_at = now() WHERE store_id = v_store_id AND id = _customer_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'cliente não encontrado'; END IF;

  RETURN jsonb_build_object('success',true,'email',v_email);
END $$;

CREATE OR REPLACE FUNCTION "papelemi_engine"."migrate_visitor_to_customer"("_visitor_id" "uuid") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET search_path = pg_catalog, papelemi_engine, pg_temp
    AS $$
DECLARE
  v_caller uuid := auth.uid();
  v_caller_email text;
  v record;
  v_existing uuid;
  v_new_id uuid;
  v_name text;
  v_notes text;
  v_store_id uuid := papelemi_private.current_store_id();
BEGIN
  IF v_caller IS NULL OR v_store_id IS NULL OR NOT papelemi_engine.has_role(v_caller,'admin') THEN
    RAISE EXCEPTION 'forbidden';
  END IF;
  SELECT email INTO v_caller_email FROM papelemi_engine.profiles WHERE id = v_caller;

  SELECT * INTO v FROM papelemi_engine.visitors WHERE store_id = v_store_id AND id = _visitor_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'visitor não encontrado'; END IF;

  IF coalesce(trim(v.whatsapp_phone),'') <> '' THEN
    SELECT id INTO v_existing FROM papelemi_engine.customers
      WHERE store_id = v_store_id AND regexp_replace(coalesce(whatsapp,''),'\D','','g')
          = regexp_replace(v.whatsapp_phone,'\D','','g')
      LIMIT 1;
  END IF;

  IF v_existing IS NOT NULL THEN
    UPDATE papelemi_engine.visitors SET customer_id = v_existing WHERE store_id = v_store_id AND id = _visitor_id;
    INSERT INTO papelemi_engine.contact_migration_audit
      (source_kind, source_id, target_customer_id, target_whatsapp, status, message, performed_by, performed_by_email)
    VALUES ('visitor', _visitor_id::text, v_existing, v.whatsapp_phone, 'linked',
            'Visitante vinculado a cliente existente', v_caller, v_caller_email);
    RETURN jsonb_build_object('success',true,'customer_id',v_existing,'created',false);
  END IF;

  v_name := coalesce(nullif(trim(v.whatsapp_phone),''), 'Visitante ' || left(v.id::text,8));
  v_notes := concat_ws(E'\n',
    'Migrado de visitante ' || v.id,
    CASE WHEN v.ip IS NOT NULL THEN 'IP: ' || host(v.ip) END,
    CASE WHEN v.ip_city IS NOT NULL THEN 'Origem IP: '||v.ip_city||'/'||coalesce(v.ip_region,'')||' '||coalesce(v.ip_country,'') END
  );

  INSERT INTO papelemi_engine.customers (store_id, name, whatsapp, city, state, source, status, notes, created_by)
  VALUES (v_store_id, v_name, v.whatsapp_phone, v.ip_city, v.ip_region, 'visitante', 'lead', v_notes, v_caller)
  RETURNING id INTO v_new_id;

  UPDATE papelemi_engine.visitors SET customer_id = v_new_id WHERE store_id = v_store_id AND id = _visitor_id;

  INSERT INTO papelemi_engine.contact_migration_audit
    (source_kind, source_id, target_customer_id, target_whatsapp, status, message, performed_by, performed_by_email)
  VALUES ('visitor', _visitor_id::text, v_new_id, v.whatsapp_phone, 'success',
          'Cliente criado a partir de visitante', v_caller, v_caller_email);

  RETURN jsonb_build_object('success',true,'customer_id',v_new_id,'created',true);
END $$;

CREATE OR REPLACE FUNCTION "papelemi_engine"."approve_catalog_security"("_scan_id" "uuid", "_reason" "text") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET search_path = pg_catalog, papelemi_engine, pg_temp
    AS $$ BEGIN IF papelemi_private.current_store_id() IS NULL OR NOT papelemi_engine.has_role(auth.uid(),'admin') THEN RAISE EXCEPTION 'Admin access required' USING ERRCODE='42501'; END IF; IF _reason IS NULL OR length(btrim(_reason))<10 THEN RAISE EXCEPTION 'Provide a detailed approval reason'; END IF; IF _scan_id IS NULL OR _scan_id IS DISTINCT FROM papelemi_engine.unresolved_catalog_security_scan() THEN RAISE EXCEPTION 'Blocking scan changed, refresh first'; END IF; INSERT INTO papelemi_engine.catalog_security_approvals(store_id,scan_id,approved_by,reason) VALUES(papelemi_private.current_store_id(),_scan_id,auth.uid(),btrim(_reason)) ON CONFLICT(scan_id) DO NOTHING; END; $$;

CREATE OR REPLACE FUNCTION "papelemi_engine"."catalog_security_status"() RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET search_path = pg_catalog, papelemi_engine, pg_temp
    AS $$ DECLARE blocked_scan uuid; enabled boolean; v_store_id uuid := papelemi_private.current_store_id(); BEGIN IF v_store_id IS NULL THEN RAISE EXCEPTION 'Store context required' USING ERRCODE='42501'; END IF; IF NOT(papelemi_engine.has_role(auth.uid(),'admin') OR papelemi_engine.has_role(auth.uid(),'editor')) THEN RAISE EXCEPTION 'Access denied' USING ERRCODE='42501'; END IF; SELECT coalesce(block_catalog,true) INTO enabled FROM papelemi_engine.operational_settings WHERE store_id=v_store_id AND id=true; blocked_scan:=papelemi_engine.unresolved_catalog_security_scan(); RETURN jsonb_build_object('blocked',coalesce(enabled,true) AND blocked_scan IS NOT NULL,'scan_id',blocked_scan,'approved',false); END; $$;

CREATE OR REPLACE FUNCTION "papelemi_engine"."unresolved_catalog_security_scan"() RETURNS "uuid"
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET search_path = pg_catalog, papelemi_engine, pg_temp
    AS $$ WITH latest AS (SELECT findings FROM papelemi_engine.security_scan_runs WHERE store_id=papelemi_private.current_store_id() AND status='ok' ORDER BY created_at DESC,id DESC LIMIT 1) SELECT r.id FROM papelemi_engine.security_scan_runs r WHERE r.store_id=papelemi_private.current_store_id() AND r.status='ok' AND r.high_regression AND NOT EXISTS(SELECT 1 FROM papelemi_engine.catalog_security_approvals a WHERE a.store_id=r.store_id AND a.scan_id=r.id) AND EXISTS (SELECT 1 FROM jsonb_array_elements(r.findings) f CROSS JOIN latest l CROSS JOIN LATERAL jsonb_array_elements(l.findings) c WHERE f->>'severity' IN ('high','critical') AND c->>'severity' IN ('high','critical') AND f->>'id'=c->>'id' AND f->>'package'=c->>'package') ORDER BY r.created_at DESC,r.id DESC LIMIT 1; $$;

-- Trigger-only and internal scan functions are not browser-callable RPCs.
REVOKE ALL ON FUNCTION papelemi_engine.track_product_version() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION papelemi_engine.sync_product_slugs_from_products() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION papelemi_engine.auto_create_redirect_on_slug_change() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION papelemi_engine.audit_home_sections() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION papelemi_engine.audit_pdp_sections() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION papelemi_engine.mark_sitemap_dirty() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION papelemi_engine.bump_search_cache_version() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION papelemi_engine.unresolved_catalog_security_scan() FROM PUBLIC, anon, authenticated, service_role;

-- Default-deny browser execution for every SECURITY DEFINER function that is
-- not an explicitly reviewed RPC. Trigger/internal functions remain callable
-- by their owning SECURITY DEFINER routines but are not browser endpoints.
DO $$
DECLARE
  v_function record;
BEGIN
  FOR v_function IN
    SELECT p.oid::regprocedure AS signature
    FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'papelemi_engine'
      AND p.prosecdef
      AND p.proname NOT IN (
        'get_user_stores','set_store_context','clear_store_context',
        'get_unified_profile','get_unified_timeline','check_resend_email_cooldown',
        'apply_default_weight','save_product_full','revert_product_version',
        'retry_image_processing_job','mark_visitor_as_lead',
        'migrate_customer_to_user_link','migrate_visitor_to_customer',
        'approve_catalog_security','catalog_security_status','request_admin_access'
      )
  LOOP
    EXECUTE format(
      'REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon, authenticated',
      v_function.signature
    );
  END LOOP;
END;
$$;
