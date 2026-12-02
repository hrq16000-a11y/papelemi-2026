-- ARQUIVO 4: 20261202120300_tenant_rls_boundary.sql
BEGIN;

DO $$
DECLARE
    v_store_id UUID;
    v_table TEXT;
    v_relid REGCLASS;
    v_attnum SMALLINT;
    v_fk_name TEXT;
    v_idx_name TEXT;
    v_expected_count INTEGER := 140;

    v_tables TEXT[] := ARRAY[
        'access_request_notifications',
        'admin_access_requests',
        'admin_usage_aggregates',
        'catalog_security_approvals',
        'contact_migration_audit',
        'data_deletion_requests',
        'review_import_audit',
        'role_promotion_audit',
        'blog_posts',
        'categories',
        'collection_products',
        'collections',
        'combination_pages_registry',
        'coupon_uses',
        'coupons',
        'editorial_stories',
        'faqs',
        'kit_products',
        'kits',
        'occasion_landings',
        'occasions',
        'product_faqs',
        'product_occasions',
        'product_reviews',
        'product_segments',
        'product_slugs',
        'product_tags',
        'product_versions',
        'products',
        'reserved_slugs',
        'search_audit_log',
        'search_boosts',
        'search_query_log',
        'search_synonyms',
        'segments',
        'tags',
        'testimonials',
        'theme_hubs',
        'after_sales_followups',
        'after_sales_rules',
        'customers',
        'order_items',
        'order_status_notifications',
        'orders',
        'payment_events',
        'shipping_audit_logs',
        'shipping_providers',
        'shipping_quote_cache',
        'shipping_quote_rate_limits',
        'shipping_rules',
        'shipping_settings',
        'tracking_email_log',
        'cookie_consent_config',
        'cookie_consents',
        'hero_slides',
        'home_section_audit',
        'home_sections',
        'homepage_blocks',
        'menu_items',
        'operational_settings',
        'page_versions',
        'pages',
        'pdp_section_audit',
        'pdp_sections',
        'redirects',
        'social_proof_settings',
        'stale_bundle_logs',
        'store_settings',
        'image_processing_jobs',
        'instagram_embed_failures',
        'instagram_feed_embeds',
        'instagram_post_attempts',
        'instagram_posts',
        'instagram_sync_history',
        'media_assets',
        'media_audit_runs',
        'merchant_feed_snapshots',
        'notification_preferences',
        'pdp_badge_events',
        'pdp_funnel_events',
        'push_subscriptions',
        'support_messages',
        'support_threads',
        'telemetry_alert_state',
        'user_roles',
        'visitor_pageviews',
        'visitor_sessions',
        'visitors',
        'web_vitals_reports',
        'wishlist_shares',
        'wishlists',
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
        'seo_submission_log',
        'seo_system_finalization_snapshots',
        'seo_system_health_snapshots',
        'seo_systemic_risk_registry',
        'seo_unified_bus_snapshots',
        'seo_unified_nexus_snapshots',
        'seo_url_status'
    ]::TEXT[];

BEGIN

    IF array_length(v_tables, 1) <> v_expected_count THEN
        RAISE EXCEPTION
            'R14.1: lista tenant-specific inválida. Esperado %, encontrado %',
            v_expected_count,
            array_length(v_tables, 1);
    END IF;

    SELECT id
      INTO v_store_id
      FROM public.stores
     WHERE store_key = 'papelemi';

    IF v_store_id IS NULL THEN
        RAISE EXCEPTION 'R14.1: UUID da PapeLemi não encontrado';
    END IF;

    FOREACH v_table IN ARRAY v_tables
    LOOP
        v_relid := to_regclass(format('papelemi_engine.%I', v_table));

        IF v_relid IS NULL THEN
            RAISE EXCEPTION
                'R14.1: tabela tenant-specific ausente: papelemi_engine.%',
                v_table;
        END IF;
    END LOOP;

    -- Backfill does not need legacy audit/version side effects. Disable only
    -- user triggers (not internal FK triggers) on the tenant tables.
    FOREACH v_table IN ARRAY v_tables
    LOOP
        EXECUTE format(
            'ALTER TABLE papelemi_engine.%I DISABLE TRIGGER USER',
            v_table
        );
    END LOOP;

    FOREACH v_table IN ARRAY v_tables
    LOOP

        v_relid := to_regclass(
            format('papelemi_engine.%I', v_table)
        );

        IF v_relid IS NULL THEN
            RAISE EXCEPTION
                'R14.1: tabela tenant-specific ausente: papelemi_engine.%',
                v_table;
        END IF;

        EXECUTE format(
            'ALTER TABLE papelemi_engine.%I
             ADD COLUMN IF NOT EXISTS store_id UUID',
            v_table
        );

        EXECUTE format(
            'UPDATE papelemi_engine.%I
                SET store_id = $1
              WHERE store_id IS NULL',
            v_table
        )
        USING v_store_id;

        EXECUTE format(
            'ALTER TABLE papelemi_engine.%I
             ALTER COLUMN store_id SET NOT NULL',
            v_table
        );

        SELECT attnum
          INTO v_attnum
          FROM pg_attribute
         WHERE attrelid = v_relid
           AND attname = 'store_id'
           AND NOT attisdropped;

        IF NOT EXISTS (
            SELECT 1
              FROM pg_constraint
             WHERE conrelid = v_relid
               AND contype = 'f'
               AND confrelid = 'public.stores'::regclass
               AND conkey = ARRAY[v_attnum]::SMALLINT[]
        ) THEN

            v_fk_name :=
                'r14_' || substr(md5(v_table), 1, 12)
                || '_store_fk';

            EXECUTE format(
                'ALTER TABLE papelemi_engine.%I
                 ADD CONSTRAINT %I
                 FOREIGN KEY (store_id)
                 REFERENCES public.stores(id)',
                v_table,
                v_fk_name
            );

        END IF;

        v_idx_name :=
            'r14_' || substr(md5(v_table), 1, 16)
            || '_store_idx';

        EXECUTE format(
            'CREATE INDEX IF NOT EXISTS %I
             ON papelemi_engine.%I (store_id)',
            v_idx_name,
            v_table
        );

        EXECUTE format(
            'ALTER TABLE papelemi_engine.%I
             ENABLE ROW LEVEL SECURITY',
            v_table
        );

        IF NOT EXISTS (
            SELECT 1
              FROM pg_policies
             WHERE schemaname = 'papelemi_engine'
               AND tablename = v_table
               AND policyname = 'r14_tenant_boundary'
        ) THEN

            EXECUTE format(
                $policy$
                CREATE POLICY r14_tenant_boundary
                ON papelemi_engine.%I
                AS RESTRICTIVE
                FOR ALL
                TO authenticated
                USING (
                    papelemi_private.can_access_store(
                        (SELECT auth.uid()),
                        store_id
                    )
                )
                WITH CHECK (
                    papelemi_private.can_access_store(
                        (SELECT auth.uid()),
                        store_id
                    )
                )
                $policy$,
                v_table
            );

        END IF;

    END LOOP;

    IF (
        SELECT count(*)
          FROM pg_policies
         WHERE schemaname = 'papelemi_engine'
           AND policyname = 'r14_tenant_boundary'
           AND tablename = ANY(v_tables)
    ) <> v_expected_count THEN

        RAISE EXCEPTION
            'R14.1: quantidade incorreta de políticas tenant';
    END IF;

    IF EXISTS (
        SELECT 1
          FROM unnest(v_tables) AS t(table_name)
          WHERE NOT EXISTS (
              SELECT 1
                FROM information_schema.columns c
               WHERE c.table_schema = 'papelemi_engine'
                 AND c.table_name = t.table_name
                 AND c.column_name = 'store_id'
                 AND c.is_nullable = 'NO'
          )
    ) THEN

        RAISE EXCEPTION
            'R14.1: existem tabelas sem store_id NOT NULL';

    END IF;

    FOREACH v_table IN ARRAY v_tables
    LOOP
        EXECUTE format(
            'ALTER TABLE papelemi_engine.%I ENABLE TRIGGER USER',
            v_table
        );
    END LOOP;

END;
$$;

COMMIT;
