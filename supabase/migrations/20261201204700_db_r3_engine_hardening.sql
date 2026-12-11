-- REVIEW ONLY. Proposed migration after 20261126020000, before Data API exposure.
-- PapeLemi only; the already-deployed public tables and Auth identities are preserved.
-- Run in a single migration transaction (the migration runner owns BEGIN/COMMIT).
SET LOCAL search_path = pg_catalog, pg_temp;
SET LOCAL row_security = on;

-- Keep the Data API allowlist closed until stage C. Authenticated retains schema USAGE
-- only for internal Storage RLS/helper evaluation; anon has no schema usage.
REVOKE ALL ON SCHEMA papelemi_engine FROM PUBLIC, anon;
GRANT USAGE ON SCHEMA papelemi_engine TO authenticated, service_role;
REVOKE CREATE ON SCHEMA papelemi_engine FROM service_role;

-- 1-3: keep the SECURITY DEFINER role lookup in a non-exposed schema.
-- The exposed engine helper is SECURITY INVOKER and reveals only the caller's own role.
CREATE SCHEMA IF NOT EXISTS papelemi_private AUTHORIZATION postgres;
ALTER SCHEMA papelemi_private OWNER TO postgres;
REVOKE ALL ON SCHEMA papelemi_private FROM PUBLIC, anon, authenticated, service_role;
GRANT USAGE ON SCHEMA papelemi_private TO authenticated, service_role;

CREATE OR REPLACE FUNCTION papelemi_private.has_role(
  _user_id uuid, _role papelemi_engine.app_role
) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, papelemi_engine, pg_temp
AS $function$
  SELECT CASE
    WHEN _user_id IS NULL OR _role IS NULL THEN false
    WHEN current_setting('role', true) = 'service_role'
         OR session_user = 'service_role'
      THEN EXISTS (
        SELECT 1 FROM papelemi_engine.user_roles r
        WHERE r.user_id = _user_id AND r.role = _role
      )
    WHEN auth.uid() IS DISTINCT FROM _user_id
         OR coalesce(auth.jwt()->>'is_anonymous', 'false') = 'true'
      THEN false
    ELSE EXISTS (
      SELECT 1 FROM papelemi_engine.user_roles r
      WHERE r.user_id = auth.uid() AND r.role = _role
    )
  END
$function$;
REVOKE ALL ON FUNCTION papelemi_private.has_role(uuid, papelemi_engine.app_role)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION papelemi_private.has_role(uuid, papelemi_engine.app_role)
  TO authenticated, service_role;

CREATE OR REPLACE FUNCTION papelemi_engine.has_role(
  _user_id uuid, _role papelemi_engine.app_role
) RETURNS boolean
LANGUAGE sql STABLE SECURITY INVOKER
SET search_path = pg_catalog, papelemi_engine, pg_temp
AS $function$
  SELECT papelemi_private.has_role(_user_id, _role)
$function$;

-- Revoke every existing browser grant before restoring the reviewed RPC allowlist.
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA papelemi_engine FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION papelemi_engine.has_role(uuid, papelemi_engine.app_role)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION papelemi_engine.has_role(uuid, papelemi_engine.app_role)
  TO authenticated, service_role;

-- Explicitly preserve the maintenance/lead RPCs only for the backend.
-- No unreviewed SECURITY DEFINER body is reachable from browser roles.
ALTER FUNCTION papelemi_engine.cleanup_pdp_badge_events() SET search_path = pg_catalog, pg_temp;
ALTER FUNCTION papelemi_engine.mark_visitor_as_lead(uuid, text) SET search_path = pg_catalog, pg_temp;
REVOKE ALL ON FUNCTION papelemi_engine.cleanup_pdp_badge_events(),
  papelemi_engine.mark_visitor_as_lead(uuid, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION papelemi_engine.cleanup_pdp_badge_events(),
  papelemi_engine.mark_visitor_as_lead(uuid, text) TO service_role;

-- 4-5: disable direct telemetry ingestion; never proxy it through a public Edge.
-- Preserve function signatures while making the funnel RPC an inert no-op.
CREATE OR REPLACE FUNCTION papelemi_engine.track_pdp_funnel_batch(_events jsonb)
RETURNS void LANGUAGE plpgsql SECURITY INVOKER
SET search_path = pg_catalog, pg_temp
AS $function$ BEGIN RETURN; END; $function$;
REVOKE ALL ON FUNCTION papelemi_engine.track_pdp_funnel_batch(jsonb),
  papelemi_engine.track_pageview(text, uuid, text, text, text, text, text, text, text),
  papelemi_engine.track_heartbeat(text, uuid, integer, integer),
  papelemi_engine.log_search(text, integer, text),
  papelemi_engine.record_product_slug_hit(text)
FROM PUBLIC, anon, authenticated;
-- The search ranking function calls this logger, so keep its signature inert.
CREATE OR REPLACE FUNCTION papelemi_engine.log_search(
  _q text, _result_count integer, _suggestion text DEFAULT NULL
) RETURNS void LANGUAGE plpgsql SECURITY INVOKER
SET search_path = pg_catalog, pg_temp
AS $function$ BEGIN RETURN; END; $function$;
-- Do not grant the disabled funnel function even to the server.
REVOKE EXECUTE ON FUNCTION papelemi_engine.track_pdp_funnel_batch(jsonb) FROM service_role;

-- Block direct browser writes to the telemetry tables, including signed-in users.
-- Preserve their SELECT permissions for reports (admin RLS below).
REVOKE INSERT, UPDATE, DELETE, TRUNCATE, TRIGGER, REFERENCES, MAINTAIN
ON TABLE papelemi_engine.pdp_badge_events, papelemi_engine.pdp_funnel_events,
  papelemi_engine.visitors, papelemi_engine.visitor_pageviews,
  papelemi_engine.visitor_sessions, papelemi_engine.cookie_consents,
  papelemi_engine.search_query_log, papelemi_engine.web_vitals_reports,
  papelemi_engine.stale_bundle_logs, papelemi_engine.instagram_embed_failures
FROM PUBLIC, anon, authenticated;

-- 6: current and future ACLs. Existing legacy object privileges stay intact.
REVOKE ALL ON ALL TABLES IN SCHEMA papelemi_engine FROM PUBLIC, anon;
REVOKE ALL ON ALL SEQUENCES IN SCHEMA papelemi_engine FROM PUBLIC, anon;
REVOKE TRUNCATE, TRIGGER, REFERENCES, MAINTAIN
ON ALL TABLES IN SCHEMA papelemi_engine FROM authenticated;
REVOKE UPDATE ON ALL SEQUENCES IN SCHEMA papelemi_engine FROM authenticated;

-- Remove PostgreSQL's implicit global PUBLIC EXECUTE on future functions.
-- Table/sequence defaults are changed only in the affected schemas, not globally.
ALTER DEFAULT PRIVILEGES FOR ROLE postgres
  REVOKE EXECUTE ON FUNCTIONS FROM PUBLIC;

-- Remove the source migration's explicit browser defaults for future engine objects.
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA papelemi_engine
  REVOKE ALL ON FUNCTIONS FROM PUBLIC, anon, authenticated;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA papelemi_engine
  REVOKE ALL ON TABLES FROM PUBLIC, anon, authenticated;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA papelemi_engine
  REVOKE ALL ON SEQUENCES FROM PUBLIC, anon, authenticated;

-- Stop legacy public auto-grants for NEW objects, not existing storefront.
REVOKE CREATE ON SCHEMA public FROM PUBLIC, anon, authenticated;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public
  REVOKE ALL ON TABLES FROM PUBLIC, anon, authenticated;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public
  REVOKE ALL ON SEQUENCES FROM PUBLIC, anon, authenticated;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public
  REVOKE ALL ON FUNCTIONS FROM PUBLIC, anon, authenticated;

-- Protect legacy-compatible secret-bearing engine tables (service server only).
REVOKE ALL ON TABLE papelemi_engine.shipping_providers,
  papelemi_engine.operational_worker_credentials, papelemi_engine.internal_function_secrets
FROM PUBLIC, anon, authenticated;

-- RLS: preserve the 246 source policies, including owner-scoped customer access
-- and published catalog reads. Do not AND a blanket admin-only policy over them.
DO $guard$
DECLARE t record;
BEGIN
  FOR t IN SELECT c.relname
             FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
            WHERE n.nspname = 'papelemi_engine' AND c.relkind IN ('r','p')
  LOOP
    EXECUTE format('ALTER TABLE papelemi_engine.%I ENABLE ROW LEVEL SECURITY', t.relname);
  END LOOP;

  IF EXISTS (
    SELECT 1 FROM pg_class c
    JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'papelemi_engine'
      AND c.relkind IN ('r','p')
      AND NOT c.relrowsecurity
  ) THEN
    RAISE EXCEPTION 'DB-R3: an engine table is missing RLS';
  END IF;
END
$guard$;

-- Views are not protected by table RLS unless security_invoker is enabled.
-- Only existing invoker views keep authenticated SELECT. Materialized views
-- cannot inherit RLS, so they remain server-only.
DO $views$
DECLARE v record;
BEGIN
  FOR v IN SELECT c.relname,c.relkind
             FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
            WHERE n.nspname='papelemi_engine' AND c.relkind IN ('v','m')
  LOOP
    EXECUTE format('REVOKE ALL ON TABLE papelemi_engine.%I FROM PUBLIC, anon, authenticated',v.relname);
    IF v.relkind='v' THEN
      EXECUTE format('ALTER VIEW papelemi_engine.%I SET (security_invoker = true, security_barrier = true)',v.relname);
      EXECUTE format('GRANT SELECT ON TABLE papelemi_engine.%I TO authenticated',v.relname);
    END IF;
  END LOOP;
END
$views$;

-- Explicit RPC signatures from pinned Git source, not wildcard grants.
-- The admin RPCs below have in-body role checks. Pure invoker helpers are
-- required by expression indexes, search, normalization and trigger paths.

CREATE OR REPLACE FUNCTION "papelemi_engine"."catalog_security_status"() RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'papelemi_engine', 'pg_catalog', 'public', 'pg_temp'
    AS $$ DECLARE blocked_scan uuid; enabled boolean; BEGIN IF NOT (papelemi_engine.has_role(auth.uid(),'admin') OR papelemi_engine.has_role(auth.uid(),'editor')) THEN RAISE EXCEPTION 'Access denied' USING ERRCODE='42501'; END IF; SELECT coalesce(block_catalog,true) INTO enabled FROM papelemi_engine.operational_settings WHERE id=true; blocked_scan:=papelemi_engine.unresolved_catalog_security_scan(); RETURN jsonb_build_object('blocked',coalesce(enabled,true) AND blocked_scan IS NOT NULL,'scan_id',blocked_scan,'approved',false); END; $$;

CREATE OR REPLACE FUNCTION "papelemi_engine"."retry_image_processing_job"("_id" "uuid") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'papelemi_engine', 'pg_catalog', 'public', 'pg_temp'
    AS $function$ BEGIN IF NOT (papelemi_engine.has_role(auth.uid(),'admin') OR papelemi_engine.has_role(auth.uid(),'editor')) THEN RAISE EXCEPTION 'Access denied' USING ERRCODE='42501'; END IF; UPDATE papelemi_engine.image_processing_jobs SET status='pending',attempts=0,error=NULL,processed_at=NULL WHERE id=_id AND status IN ('error','retry'); IF NOT FOUND THEN RAISE EXCEPTION 'Job is not eligible for retry'; END IF; END; $function$;

CREATE OR REPLACE FUNCTION "papelemi_engine"."save_product_full"("_payload" "jsonb") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'papelemi_engine', 'pg_catalog', 'public', 'pg_temp'
    AS $$
DECLARE
  v_uid          uuid := auth.uid();
  v_is_admin     boolean;
  v_is_editor    boolean;
  v_id           uuid;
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
  IF NOT (v_is_admin OR v_is_editor) THEN RAISE EXCEPTION 'forbidden' USING ERRCODE = '42501'; END IF;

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
      name, slug, description, long_description, price, original_price,
      min_quantity, pix_discount, production_days, weight, category_id,
      badge, rating, images, features, keywords, is_active,
      personalization_enabled, personalization_label, personalization_placeholder,
      personalization_options,
      google_product_category, editorial_content, featured_weight, production_speed,
      pdp_badge_override, show_quick_summary, show_min_quantity,
      length_cm, width_cm, height_cm, requires_shipping,
      external_ref
    ) VALUES (
      v_product->>'name',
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
      AND updated_at = v_expected
    RETURNING * INTO v_row;

    IF NOT FOUND THEN
      IF NOT EXISTS (SELECT 1 FROM papelemi_engine.products WHERE id = v_id) THEN
        RAISE EXCEPTION 'Produto não encontrado' USING ERRCODE = '23503';
      END IF;
      RAISE EXCEPTION 'stale_version' USING ERRCODE = '40001', HINT = 'stale_version';
    END IF;
  END IF;

  DELETE FROM papelemi_engine.product_occasions WHERE product_id = v_row.id AND NOT (occasion_id = ANY(v_occ_ids));
  INSERT INTO papelemi_engine.product_occasions (product_id, occasion_id)
  SELECT v_row.id, x FROM unnest(v_occ_ids) x ON CONFLICT (product_id, occasion_id) DO NOTHING;

  DELETE FROM papelemi_engine.product_tags WHERE product_id = v_row.id AND NOT (tag_id = ANY(v_tag_ids));
  INSERT INTO papelemi_engine.product_tags (product_id, tag_id)
  SELECT v_row.id, x FROM unnest(v_tag_ids) x ON CONFLICT (product_id, tag_id) DO NOTHING;

  DELETE FROM papelemi_engine.product_segments WHERE product_id = v_row.id AND NOT (segment_id = ANY(v_seg_ids));
  INSERT INTO papelemi_engine.product_segments (product_id, segment_id)
  SELECT v_row.id, x FROM unnest(v_seg_ids) x ON CONFLICT (product_id, segment_id) DO NOTHING;

  RETURN jsonb_build_object('id', v_row.id, 'slug', v_row.slug, 'updated_at', v_row.updated_at, 'row', to_jsonb(v_row));
END;
$$;
-- Lock search_path on every SECURITY DEFINER function, including trigger helpers.
-- pg_catalog is first; untrusted/public schemas are not on this path.
DO $search_path$
DECLARE f record;
BEGIN
  FOR f IN
    SELECT p.oid::regprocedure AS signature
    FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'papelemi_engine'
      AND p.prosecdef
  LOOP
    EXECUTE format(
      'ALTER FUNCTION %s SET search_path = pg_catalog, papelemi_engine, pg_temp',
      f.signature
    );
  END LOOP;
END
$search_path$;

GRANT EXECUTE ON FUNCTION "papelemi_engine"."admin_audit_anomalies"("_window_hours" integer, "_threshold" integer) TO "authenticated";
GRANT EXECUTE ON FUNCTION "papelemi_engine"."apply_default_weight"("_default_kg" numeric) TO "authenticated";
GRANT EXECUTE ON FUNCTION "papelemi_engine"."approve_catalog_security"("_scan_id" "uuid", "_reason" "text") TO "authenticated";
GRANT EXECUTE ON FUNCTION "papelemi_engine"."audit_system_dump"() TO "authenticated";
GRANT EXECUTE ON FUNCTION "papelemi_engine"."catalog_security_status"() TO "authenticated";
GRANT EXECUTE ON FUNCTION "papelemi_engine"."check_resend_email_cooldown"("_order_id" "uuid") TO "authenticated";
GRANT EXECUTE ON FUNCTION "papelemi_engine"."gen_external_ref"("_prefix" "text", "_slug" "text", "_fallback" "text") TO "authenticated";
GRANT EXECUTE ON FUNCTION "papelemi_engine"."gen_img_ref"("_prefix" "text", "_hint" "text") TO "authenticated";
GRANT EXECUTE ON FUNCTION "papelemi_engine"."get_unified_profile"("_kind" "text", "_id" "text") TO "authenticated";
GRANT EXECUTE ON FUNCTION "papelemi_engine"."get_unified_timeline"("_visitor_ids" "text"[], "_limit" integer) TO "authenticated";
GRANT EXECUTE ON FUNCTION "papelemi_engine"."list_admin_audit_timeline"("_search" "text", "_status" "text", "_source" "text", "_from" timestamp with time zone, "_to" timestamp with time zone, "_sort_key" "text", "_sort_dir" "text", "_limit" integer, "_offset" integer) TO "authenticated";
GRANT EXECUTE ON FUNCTION "papelemi_engine"."list_all_users"("_search" "text", "_role" "text") TO "authenticated";
GRANT EXECUTE ON FUNCTION "papelemi_engine"."list_all_users_paginated"("_search" "text", "_role" "text", "_source" "text", "_whatsapp" "text", "_ip" "text", "_sort_key" "text", "_sort_dir" "text", "_limit" integer, "_offset" integer) TO "authenticated";
GRANT EXECUTE ON FUNCTION "papelemi_engine"."list_contact_migration_audit"("_search" "text", "_status" "text", "_kind" "text", "_limit" integer, "_offset" integer) TO "authenticated";
GRANT EXECUTE ON FUNCTION "papelemi_engine"."list_cron_jobs"() TO "authenticated";
GRANT EXECUTE ON FUNCTION "papelemi_engine"."list_cron_runs"("p_limit" integer) TO "authenticated";
GRANT EXECUTE ON FUNCTION "papelemi_engine"."list_user_audit"("_email" "text", "_from" timestamp with time zone, "_to" timestamp with time zone, "_status" "text", "_limit" integer, "_offset" integer) TO "authenticated";
GRANT EXECUTE ON FUNCTION "papelemi_engine"."migrate_customer_to_user_link"("_customer_id" "uuid", "_user_id" "uuid") TO "authenticated";
GRANT EXECUTE ON FUNCTION "papelemi_engine"."migrate_visitor_to_customer"("_visitor_id" "uuid") TO "authenticated";
GRANT EXECUTE ON FUNCTION "papelemi_engine"."normalize_phone_digits"("_v" "text") TO "authenticated";
GRANT EXECUTE ON FUNCTION "papelemi_engine"."normalize_search"("_s" "text") TO "authenticated";
GRANT EXECUTE ON FUNCTION "papelemi_engine"."normalize_slug"("_s" "text") TO "authenticated";
GRANT EXECUTE ON FUNCTION "papelemi_engine"."pdp_badge_stats"("_from" timestamp with time zone, "_to" timestamp with time zone) TO "authenticated";
GRANT EXECUTE ON FUNCTION "papelemi_engine"."pdp_funnel_stats"("_from" timestamp with time zone, "_to" timestamp with time zone) TO "authenticated";
GRANT EXECUTE ON FUNCTION "papelemi_engine"."promote_user_to_admin"("_email" "text") TO "authenticated";
GRANT EXECUTE ON FUNCTION "papelemi_engine"."rebuild_media_inventory"() TO "authenticated";
GRANT EXECUTE ON FUNCTION "papelemi_engine"."refresh_admin_audit_timeline"() TO "authenticated";
GRANT EXECUTE ON FUNCTION "papelemi_engine"."reject_admin_request"("_user_id" "uuid", "_reason" "text") TO "authenticated";
GRANT EXECUTE ON FUNCTION "papelemi_engine"."resolve_product_slug"("_slug" "text") TO "authenticated";
GRANT EXECUTE ON FUNCTION "papelemi_engine"."retry_image_processing_job"("_id" "uuid") TO "authenticated";
GRANT EXECUTE ON FUNCTION "papelemi_engine"."revert_product_version"("_version_id" "uuid", "_fields" "text"[]) TO "authenticated";
GRANT EXECUTE ON FUNCTION "papelemi_engine"."save_product_full"("_payload" "jsonb") TO "authenticated";
GRANT EXECUTE ON FUNCTION "papelemi_engine"."search_products"("_q" "text", "_limit" integer, "_category_id" "uuid", "_min_price" numeric, "_max_price" numeric, "_offset" integer) TO "authenticated";
GRANT EXECUTE ON FUNCTION "papelemi_engine"."set_user_role"("_user_id" "uuid", "_role" "text", "_action" "text") TO "authenticated";
GRANT EXECUTE ON FUNCTION "papelemi_engine"."update_user_profile"("_user_id" "uuid", "_full_name" "text") TO "authenticated";
GRANT EXECUTE ON FUNCTION "papelemi_engine"."users_source_counts"() TO "authenticated";
GRANT EXECUTE ON FUNCTION papelemi_engine.admin_search_preview_rank(text, integer, uuid, numeric, numeric, integer, jsonb),
  papelemi_engine.preview_search_boost(jsonb) TO authenticated;

-- Additional fail-closed checks for dangerous functions, with role grants now explicit.
REVOKE ALL ON FUNCTION papelemi_engine.operational_worker_headers(),
  papelemi_engine.create_order_with_items(jsonb, jsonb),
  papelemi_engine.sync_papelemi_admin_roles(),
  papelemi_engine.consume_shipping_quote_rate_limit(text, timestamptz, integer),
  papelemi_engine.claim_support_thread(uuid),
  papelemi_engine.request_admin_access(),
  papelemi_engine.validate_coupon(text, numeric)
FROM PUBLIC, anon, authenticated;
-- request_admin_access is safe self-service: it uses auth.uid(), rate-limits,
-- and can create only the caller's own pending request. Coupon validation stays server-only.
GRANT EXECUTE ON FUNCTION papelemi_engine.request_admin_access() TO authenticated;

-- Search ranking still calls this inert no-op; no search telemetry is persisted.
GRANT EXECUTE ON FUNCTION papelemi_engine.log_search(text, integer, text) TO authenticated;

-- Leave schema USAGE closed. Do not expose or reload PostgREST here.
