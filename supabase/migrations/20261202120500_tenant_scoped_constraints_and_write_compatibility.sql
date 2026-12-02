-- R14.2: tenant-scoped keys, relational integrity and write compatibility.
-- Safe for local replay; no production data is changed by this file until applied.
BEGIN;

CREATE OR REPLACE FUNCTION papelemi_private.resolve_request_store_id(
    p_requested_store_id UUID DEFAULT NULL
)
RETURNS UUID
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, papelemi_private, papelemi_engine, public, auth, pg_temp
AS $$
DECLARE
    v_store_id UUID;
    v_claims JSONB;
    v_user_id UUID := auth.uid();
BEGIN
    v_store_id := p_requested_store_id;

    IF v_store_id IS NULL THEN
        v_store_id := NULLIF(
            current_setting('app.current_store_id', TRUE),
            ''
        )::UUID;
    END IF;

    IF v_store_id IS NULL THEN
        v_claims := COALESCE(
            NULLIF(current_setting('request.jwt.claims', TRUE), '')::JSONB,
            '{}'::JSONB
        );
        v_store_id := NULLIF(v_claims->>'store_id', '')::UUID;
    END IF;

    IF v_store_id IS NULL THEN
        SELECT id
          INTO v_store_id
          FROM public.stores
         WHERE store_key = 'papelemi'
           AND is_active IS TRUE;
    END IF;

    IF v_store_id IS NULL OR NOT EXISTS (
        SELECT 1
          FROM public.stores
         WHERE id = v_store_id
           AND is_active IS TRUE
    ) THEN
        RAISE EXCEPTION 'Loja ausente, inexistente ou inativa'
            USING ERRCODE = '22023';
    END IF;

    IF v_user_id IS NOT NULL
       AND NOT papelemi_private.can_access_store(v_user_id, v_store_id) THEN
        RAISE EXCEPTION 'Acesso negado à loja solicitada'
            USING ERRCODE = '42501';
    END IF;

    RETURN v_store_id;
END;
$$;

REVOKE ALL ON FUNCTION papelemi_private.resolve_request_store_id(UUID)
    FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION papelemi_private.resolve_request_store_id(UUID)
    TO authenticated, service_role;

CREATE OR REPLACE FUNCTION papelemi_private.apply_store_scope()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, papelemi_private, papelemi_engine, public, auth, pg_temp
AS $$
DECLARE
    v_store_id UUID;
BEGIN
    IF TG_OP = 'DELETE' THEN
        v_store_id := papelemi_private.resolve_request_store_id(OLD.store_id);
        PERFORM set_config('app.current_store_id', v_store_id::TEXT, TRUE);
        RETURN OLD;
    END IF;

    IF TG_OP = 'UPDATE'
       AND NEW.store_id IS DISTINCT FROM OLD.store_id THEN
        RAISE EXCEPTION 'store_id é imutável; transferência exige operação administrativa dedicada'
            USING ERRCODE = '42501';
    END IF;

    v_store_id := papelemi_private.resolve_request_store_id(NEW.store_id);
    NEW.store_id := v_store_id;

    -- Permite que triggers de auditoria/filhos herdem a loja da linha de origem.
    PERFORM set_config('app.current_store_id', v_store_id::TEXT, TRUE);

    RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION papelemi_private.apply_store_scope()
    FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION papelemi_private.apply_store_scope()
    TO authenticated, service_role;

DO $$
DECLARE
    v_scope_count INTEGER;
    v_table RECORD;
    v_unique RECORD;
    v_parent RECORD;
    v_fk RECORD;
    v_index_name TEXT;
    v_match_clause TEXT;
    v_update_clause TEXT;
    v_delete_clause TEXT;
    v_deferrable_clause TEXT;
BEGIN
    SELECT count(*)
      INTO v_scope_count
      FROM pg_class c
      JOIN pg_namespace n ON n.oid = c.relnamespace
      JOIN pg_attribute a ON a.attrelid = c.oid
     WHERE n.nspname = 'papelemi_engine'
       AND c.relkind IN ('r', 'p')
       AND a.attname = 'store_id'
       AND a.attnotnull
       AND NOT a.attisdropped;

    IF v_scope_count <> 140 THEN
        RAISE EXCEPTION
            'R14.2: esperado 140 tabelas tenant com store_id NOT NULL; encontrado %',
            v_scope_count;
    END IF;

    -- Cria índices compostos equivalentes às chaves únicas existentes,
    -- sem remover ainda as chaves globais referenciadas por FKs.
    FOR v_unique IN
        SELECT
            c.relname AS table_name,
            con.conname AS constraint_name,
            string_agg(format('%I', a.attname), ', ' ORDER BY k.ord) AS column_sql
        FROM pg_constraint con
        JOIN pg_class c ON c.oid = con.conrelid
        JOIN pg_namespace n ON n.oid = c.relnamespace
        JOIN pg_attribute store_col
          ON store_col.attrelid = c.oid
         AND store_col.attname = 'store_id'
         AND store_col.attnotnull
        JOIN LATERAL unnest(con.conkey) WITH ORDINALITY AS k(attnum, ord)
          ON TRUE
        JOIN pg_attribute a
          ON a.attrelid = c.oid
         AND a.attnum = k.attnum
        WHERE con.contype = 'u'
          AND n.nspname = 'papelemi_engine'
          AND NOT (store_col.attnum = ANY(con.conkey))
        GROUP BY c.relname, con.conname
    LOOP
        v_index_name := 'r14_uq_' ||
            substr(md5(v_unique.table_name || ':' || v_unique.column_sql), 1, 20);

        EXECUTE format(
            'CREATE UNIQUE INDEX IF NOT EXISTS %I
             ON papelemi_engine.%I (store_id, %s)',
            v_index_name,
            v_unique.table_name,
            v_unique.column_sql
        );
    END LOOP;

    -- Toda FK entre tabelas tenant ganha uma chave de referência composta
    -- (store_id, chave original) na tabela pai.
    FOR v_parent IN
        SELECT DISTINCT
            parent.relname AS table_name,
            (
                SELECT string_agg(format('%I', pa.attname), ', ' ORDER BY pk.ord)
                  FROM unnest(fk.confkey) WITH ORDINALITY AS pk(attnum, ord)
                  JOIN pg_attribute pa
                    ON pa.attrelid = fk.confrelid
                   AND pa.attnum = pk.attnum
            ) AS column_sql
        FROM pg_constraint fk
        JOIN pg_class child ON child.oid = fk.conrelid
        JOIN pg_namespace child_ns ON child_ns.oid = child.relnamespace
        JOIN pg_class parent ON parent.oid = fk.confrelid
        JOIN pg_namespace parent_ns ON parent_ns.oid = parent.relnamespace
        JOIN pg_attribute child_store
          ON child_store.attrelid = child.oid
         AND child_store.attname = 'store_id'
         AND child_store.attnotnull
        JOIN pg_attribute parent_store
          ON parent_store.attrelid = parent.oid
         AND parent_store.attname = 'store_id'
         AND parent_store.attnotnull
        WHERE fk.contype = 'f'
          AND child_ns.nspname = 'papelemi_engine'
          AND parent_ns.nspname = 'papelemi_engine'
          AND NOT (child_store.attnum = ANY(fk.conkey))
          AND NOT (parent_store.attnum = ANY(fk.confkey))
    LOOP
        v_index_name := 'r14_uq_' ||
            substr(md5(v_parent.table_name || ':' || v_parent.column_sql), 1, 20);

        EXECUTE format(
            'CREATE UNIQUE INDEX IF NOT EXISTS %I
             ON papelemi_engine.%I (store_id, %s)',
            v_index_name,
            v_parent.table_name,
            v_parent.column_sql
        );
    END LOOP;

    -- Substitui FKs simples por FKs tenant-aware. Em SET NULL/DEFAULT,
    -- somente as colunas originais são alteradas; store_id nunca é zerado.
    FOR v_fk IN
        SELECT
            fk.oid,
            fk.conname,
            child.relname AS child_table,
            parent.relname AS parent_table,
            (
                SELECT string_agg(format('%I', ca.attname), ', ' ORDER BY ck.ord)
                  FROM unnest(fk.conkey) WITH ORDINALITY AS ck(attnum, ord)
                  JOIN pg_attribute ca
                    ON ca.attrelid = fk.conrelid
                   AND ca.attnum = ck.attnum
            ) AS child_columns,
            (
                SELECT string_agg(format('%I', pa.attname), ', ' ORDER BY pk.ord)
                  FROM unnest(fk.confkey) WITH ORDINALITY AS pk(attnum, ord)
                  JOIN pg_attribute pa
                    ON pa.attrelid = fk.confrelid
                   AND pa.attnum = pk.attnum
            ) AS parent_columns,
            fk.confupdtype,
            fk.confdeltype,
            fk.confmatchtype,
            fk.condeferrable,
            fk.condeferred
        FROM pg_constraint fk
        JOIN pg_class child ON child.oid = fk.conrelid
        JOIN pg_namespace child_ns ON child_ns.oid = child.relnamespace
        JOIN pg_class parent ON parent.oid = fk.confrelid
        JOIN pg_namespace parent_ns ON parent_ns.oid = parent.relnamespace
        JOIN pg_attribute child_store
          ON child_store.attrelid = child.oid
         AND child_store.attname = 'store_id'
         AND child_store.attnotnull
        JOIN pg_attribute parent_store
          ON parent_store.attrelid = parent.oid
         AND parent_store.attname = 'store_id'
         AND parent_store.attnotnull
        WHERE fk.contype = 'f'
          AND child_ns.nspname = 'papelemi_engine'
          AND parent_ns.nspname = 'papelemi_engine'
          AND NOT (child_store.attnum = ANY(fk.conkey))
          AND NOT (parent_store.attnum = ANY(fk.confkey))
    LOOP
        IF v_fk.confmatchtype = 'p' THEN
            RAISE EXCEPTION
                'R14.2: MATCH PARTIAL não suportado na FK %',
                v_fk.conname;
        END IF;

        v_match_clause := CASE v_fk.confmatchtype
            WHEN 'f' THEN 'MATCH FULL'
            ELSE 'MATCH SIMPLE'
        END;

        v_update_clause := CASE v_fk.confupdtype
            WHEN 'c' THEN 'ON UPDATE CASCADE'
            WHEN 'r' THEN 'ON UPDATE RESTRICT'
            WHEN 'n' THEN format('ON UPDATE SET NULL (%s)', v_fk.child_columns)
            WHEN 'd' THEN format('ON UPDATE SET DEFAULT (%s)', v_fk.child_columns)
            ELSE 'ON UPDATE NO ACTION'
        END;

        v_delete_clause := CASE v_fk.confdeltype
            WHEN 'c' THEN 'ON DELETE CASCADE'
            WHEN 'r' THEN 'ON DELETE RESTRICT'
            WHEN 'n' THEN format('ON DELETE SET NULL (%s)', v_fk.child_columns)
            WHEN 'd' THEN format('ON DELETE SET DEFAULT (%s)', v_fk.child_columns)
            ELSE 'ON DELETE NO ACTION'
        END;

        v_deferrable_clause := CASE
            WHEN v_fk.condeferrable AND v_fk.condeferred
                THEN 'DEFERRABLE INITIALLY DEFERRED'
            WHEN v_fk.condeferrable
                THEN 'DEFERRABLE INITIALLY IMMEDIATE'
            ELSE 'NOT DEFERRABLE'
        END;

        EXECUTE format(
            'ALTER TABLE papelemi_engine.%I DROP CONSTRAINT %I',
            v_fk.child_table,
            v_fk.conname
        );

        EXECUTE format(
            'ALTER TABLE papelemi_engine.%I
             ADD CONSTRAINT %I
             FOREIGN KEY (store_id, %s)
             REFERENCES papelemi_engine.%I (store_id, %s)
             %s %s %s %s',
            v_fk.child_table,
            v_fk.conname,
            v_fk.child_columns,
            v_fk.parent_table,
            v_fk.parent_columns,
            v_match_clause,
            v_update_clause,
            v_delete_clause,
            v_deferrable_clause
        );
    END LOOP;

    -- Depois da conversão das FKs, remove as unicidades globais antigas.
    FOR v_unique IN
        SELECT
            c.relname AS table_name,
            con.conname AS constraint_name,
            con.conindid AS index_oid,
            con.condeferrable
        FROM pg_constraint con
        JOIN pg_class c ON c.oid = con.conrelid
        JOIN pg_namespace n ON n.oid = c.relnamespace
        JOIN pg_attribute store_col
          ON store_col.attrelid = c.oid
         AND store_col.attname = 'store_id'
         AND store_col.attnotnull
        WHERE con.contype = 'u'
          AND n.nspname = 'papelemi_engine'
          AND NOT (store_col.attnum = ANY(con.conkey))
    LOOP
        IF v_unique.condeferrable THEN
            RAISE EXCEPTION
                'R14.2: revisar constraint UNIQUE deferrable %',
                v_unique.constraint_name;
        END IF;

        IF EXISTS (
            SELECT 1
              FROM pg_constraint fk
             WHERE fk.contype = 'f'
               AND fk.conindid = v_unique.index_oid
        ) THEN
            RAISE EXCEPTION
                'R14.2: FK externa ainda depende da unicidade global %',
                v_unique.constraint_name;
        END IF;

        EXECUTE format(
            'ALTER TABLE papelemi_engine.%I DROP CONSTRAINT %I',
            v_unique.table_name,
            v_unique.constraint_name
        );
    END LOOP;
END;
$$;

ALTER TABLE papelemi_engine.shipping_quote_rate_limits
    DROP CONSTRAINT IF EXISTS shipping_quote_rate_limits_pkey;
ALTER TABLE papelemi_engine.shipping_quote_rate_limits
    ADD CONSTRAINT shipping_quote_rate_limits_pkey
    PRIMARY KEY (store_id, ip_hash, window_start);

-- Índices únicos que não são constraints também precisam incluir store_id.
DROP INDEX IF EXISTS papelemi_engine.admin_access_requests_one_pending;
CREATE UNIQUE INDEX admin_access_requests_one_pending
    ON papelemi_engine.admin_access_requests (store_id, user_id)
    WHERE status = 'pending';

DROP INDEX IF EXISTS papelemi_engine.categories_external_ref_key;
CREATE UNIQUE INDEX categories_external_ref_key
    ON papelemi_engine.categories (store_id, external_ref);

DROP INDEX IF EXISTS papelemi_engine.customers_email_uniq;
CREATE UNIQUE INDEX customers_email_uniq
    ON papelemi_engine.customers (store_id, lower(email))
    WHERE email IS NOT NULL;

DROP INDEX IF EXISTS papelemi_engine.customers_email_normalized_uniq;
CREATE UNIQUE INDEX customers_email_normalized_uniq
    ON papelemi_engine.customers (store_id, email_normalized)
    WHERE email_normalized IS NOT NULL;

DROP INDEX IF EXISTS papelemi_engine.instagram_posts_shortcode_uniq;
CREATE UNIQUE INDEX instagram_posts_shortcode_uniq
    ON papelemi_engine.instagram_posts (store_id, shortcode)
    WHERE shortcode IS NOT NULL;

DROP INDEX IF EXISTS papelemi_engine.kits_external_ref_key;
CREATE UNIQUE INDEX kits_external_ref_key
    ON papelemi_engine.kits (store_id, external_ref);

DROP INDEX IF EXISTS papelemi_engine.occasions_external_ref_key;
CREATE UNIQUE INDEX occasions_external_ref_key
    ON papelemi_engine.occasions (store_id, external_ref);

DROP INDEX IF EXISTS papelemi_engine.orders_request_id_uniq;
CREATE UNIQUE INDEX orders_request_id_uniq
    ON papelemi_engine.orders (store_id, request_id)
    WHERE request_id IS NOT NULL;

DROP INDEX IF EXISTS papelemi_engine.payment_events_idem_idx;
CREATE UNIQUE INDEX payment_events_idem_idx
    ON papelemi_engine.payment_events (
        store_id,
        provider,
        COALESCE(payment_id, ''),
        COALESCE(event_id, ''),
        COALESCE(provider_status, '')
    );

DROP INDEX IF EXISTS papelemi_engine.product_slugs_one_primary_per_product;
CREATE UNIQUE INDEX product_slugs_one_primary_per_product
    ON papelemi_engine.product_slugs (store_id, product_id)
    WHERE is_primary;

DROP INDEX IF EXISTS papelemi_engine.product_slugs_slug_key;
CREATE UNIQUE INDEX product_slugs_slug_key
    ON papelemi_engine.product_slugs (store_id, slug);

DROP INDEX IF EXISTS papelemi_engine.product_slugs_slug_normalized_key;
CREATE UNIQUE INDEX product_slugs_slug_normalized_key
    ON papelemi_engine.product_slugs (store_id, slug_normalized);

DROP INDEX IF EXISTS papelemi_engine.products_external_ref_key;
CREATE UNIQUE INDEX products_external_ref_key
    ON papelemi_engine.products (store_id, external_ref);

DROP INDEX IF EXISTS papelemi_engine.search_synonyms_canonical_norm_uq;
CREATE UNIQUE INDEX search_synonyms_canonical_norm_uq
    ON papelemi_engine.search_synonyms (
        store_id,
        papelemi_engine.normalize_search(canonical_term)
    );

DROP INDEX IF EXISTS papelemi_engine.tags_external_ref_key;
CREATE UNIQUE INDEX tags_external_ref_key
    ON papelemi_engine.tags (store_id, external_ref);

DROP INDEX IF EXISTS papelemi_engine.uq_product_reviews_external;
CREATE UNIQUE INDEX uq_product_reviews_external
    ON papelemi_engine.product_reviews (store_id, source, external_review_id)
    WHERE external_review_id IS NOT NULL;

-- Default de compatibilidade: operações antigas sem store_id continuam na PapeLemi.
-- Operações multiloja devem enviar store_id explícito ou claim JWT confiável.
DO $$
DECLARE
    v_table RECORD;
    v_count INTEGER := 0;
BEGIN
    FOR v_table IN
        SELECT c.relname
          FROM pg_class c
          JOIN pg_namespace n ON n.oid = c.relnamespace
          JOIN pg_attribute a ON a.attrelid = c.oid
         WHERE n.nspname = 'papelemi_engine'
           AND c.relkind IN ('r', 'p')
           AND a.attname = 'store_id'
           AND a.attnotnull
           AND NOT a.attisdropped
         ORDER BY c.relname
    LOOP
        EXECUTE format(
            'DROP TRIGGER IF EXISTS r14_00_store_scope ON papelemi_engine.%I',
            v_table.relname
        );
        EXECUTE format(
            'CREATE TRIGGER r14_00_store_scope
             BEFORE INSERT OR UPDATE OR DELETE
             ON papelemi_engine.%I
             FOR EACH ROW
             EXECUTE FUNCTION papelemi_private.apply_store_scope()',
            v_table.relname
        );
        v_count := v_count + 1;
    END LOOP;

    IF v_count <> 140 THEN
        RAISE EXCEPTION 'R14.2: esperado 140 triggers tenant, encontrado %', v_count;
    END IF;
END;
$$;

CREATE OR REPLACE FUNCTION "papelemi_engine"."save_product_full"("_payload" "jsonb") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'papelemi_engine', 'pg_catalog', 'public', 'pg_temp'
    AS $$
DECLARE
  v_uid          uuid := auth.uid();
  v_is_admin     boolean;
  v_is_editor    boolean;
  v_id           uuid;
  v_store_id     uuid;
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
  v_store_id := papelemi_private.resolve_request_store_id(
    NULLIF(COALESCE(_payload->>'store_id', v_product->>'store_id'), '')::uuid
  );
  PERFORM set_config('app.current_store_id', v_store_id::text, TRUE);
  v_is_admin  := papelemi_private.has_store_role(v_uid, 'admin', v_store_id);
  v_is_editor := papelemi_private.has_store_role(v_uid, 'editor', v_store_id);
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
      v_store_id,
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
      COALESCE(NULLIF(v_product->>'external_ref',''), 'manual:' || gen_random_uuid()::text)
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

CREATE OR REPLACE FUNCTION "papelemi_engine"."set_user_role"("_user_id" "uuid", "_role" "text", "_action" "text") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'papelemi_engine', 'pg_catalog', 'public', 'pg_temp'
    AS $$
DECLARE
  v_caller uuid := auth.uid();
  v_caller_email text;
  v_target_email text;
  v_role papelemi_engine.app_role;
  v_store_id uuid;
BEGIN
  IF v_caller IS NULL THEN RAISE EXCEPTION 'forbidden'; END IF;
  v_store_id := papelemi_private.resolve_request_store_id(NULL);
  PERFORM set_config('app.current_store_id', v_store_id::text, TRUE);
  IF NOT papelemi_private.has_store_role(v_caller, 'admin', v_store_id) THEN
    RAISE EXCEPTION 'forbidden';
  END IF;
  IF _user_id IS NULL THEN
    RAISE EXCEPTION 'user_id obrigatório';
  END IF;
  IF _action NOT IN ('add','remove') THEN
    RAISE EXCEPTION 'action inválida (use add ou remove)';
  END IF;

  BEGIN
    v_role := _role::papelemi_engine.app_role;
  EXCEPTION WHEN others THEN
    RAISE EXCEPTION 'role inválida: %', _role;
  END;

  -- Proteção absoluta: o papel de admin nunca pode ser removido
  IF _action = 'remove' AND v_role = 'admin' THEN
    RAISE EXCEPTION 'O papel de admin não pode ser removido. Administradores mantêm acesso total permanentemente.';
  END IF;

  SELECT email INTO v_caller_email FROM papelemi_engine.profiles WHERE id = v_caller;
  SELECT email INTO v_target_email FROM papelemi_engine.profiles WHERE id = _user_id;
  IF v_target_email IS NULL THEN
    RAISE EXCEPTION 'Usuário não encontrado';
  END IF;

  IF _action = 'add' THEN
    INSERT INTO papelemi_engine.user_roles (store_id, user_id, role) VALUES (v_store_id, _user_id, v_role)
    ON CONFLICT (store_id, user_id, role) DO NOTHING;
    INSERT INTO papelemi_engine.role_promotion_audit
      (promoted_by, promoted_by_email, target_user_id, target_email, role, status, message)
    VALUES (v_caller, v_caller_email, _user_id, v_target_email, v_role::text, 'success',
            'Papel "'||v_role::text||'" adicionado via painel de usuários.');
  ELSE
    DELETE FROM papelemi_engine.user_roles WHERE store_id = v_store_id AND user_id = _user_id AND role = v_role;
    INSERT INTO papelemi_engine.role_promotion_audit
      (promoted_by, promoted_by_email, target_user_id, target_email, role, status, message)
    VALUES (v_caller, v_caller_email, _user_id, v_target_email, v_role::text, 'success',
            'Papel "'||v_role::text||'" removido via painel de usuários.');
  END IF;

  RETURN jsonb_build_object('ok', true);
END;
$$;

CREATE OR REPLACE FUNCTION "papelemi_engine"."promote_user_to_admin"("_email" "text") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'papelemi_engine', 'pg_catalog', 'public', 'pg_temp'
    AS $$
DECLARE
  v_caller uuid := auth.uid();
  v_caller_email text;
  v_target_id uuid;
  v_already boolean;
  v_store_id uuid;
BEGIN
  IF v_caller IS NULL THEN RAISE EXCEPTION 'Não autenticado'; END IF;
  v_store_id := papelemi_private.resolve_request_store_id(NULL);
  PERFORM set_config('app.current_store_id', v_store_id::text, TRUE);
  IF NOT papelemi_private.has_store_role(v_caller, 'admin', v_store_id) THEN
    RAISE EXCEPTION 'Apenas administradores da loja podem promover usuários';
  END IF;

  SELECT email INTO v_caller_email FROM papelemi_engine.profiles WHERE id = v_caller;
  SELECT id INTO v_target_id FROM papelemi_engine.profiles WHERE lower(email) = lower(_email) LIMIT 1;

  IF v_target_id IS NULL THEN
    INSERT INTO papelemi_engine.role_promotion_audit
      (promoted_by, promoted_by_email, target_email, role, status, message)
    VALUES (v_caller, v_caller_email, _email, 'admin', 'error',
            'Usuário não encontrado. Peça que ele faça login pelo menos uma vez.');
    RETURN jsonb_build_object('success', false, 'error', 'Usuário não encontrado. Peça para ele fazer login uma vez antes.');
  END IF;

  SELECT EXISTS (SELECT 1 FROM papelemi_engine.user_roles WHERE store_id = v_store_id AND user_id = v_target_id AND role = 'admin')
    INTO v_already;

  -- Marca pendente como approved (se houver)
  UPDATE papelemi_engine.admin_access_requests
     SET status = 'approved',
         reviewed_at = now(),
         reviewed_by = v_caller,
         reviewed_by_email = v_caller_email,
         updated_at = now()
   WHERE store_id = v_store_id AND user_id = v_target_id AND status = 'pending';

  IF v_already THEN
    INSERT INTO papelemi_engine.role_promotion_audit
      (promoted_by, promoted_by_email, target_user_id, target_email, role, status, message)
    VALUES (v_caller, v_caller_email, v_target_id, _email, 'admin', 'noop', 'Usuário já era admin.');
    RETURN jsonb_build_object('success', true, 'already', true);
  END IF;

  INSERT INTO papelemi_engine.user_roles (store_id, user_id, role) VALUES (v_store_id, v_target_id, 'admin');

  INSERT INTO papelemi_engine.role_promotion_audit
    (promoted_by, promoted_by_email, target_user_id, target_email, role, status, message)
  VALUES (v_caller, v_caller_email, v_target_id, _email, 'admin', 'success', NULL);

  RETURN jsonb_build_object('success', true, 'user_id', v_target_id);
END;
$$;

CREATE OR REPLACE FUNCTION "papelemi_engine"."request_admin_access"() RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'papelemi_engine', 'pg_catalog', 'public', 'pg_temp'
    AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_email text;
  v_already_admin boolean;
  v_pending_id uuid;
  v_last timestamptz;
  v_new_id uuid;
  v_store_id uuid;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Não autenticado' USING ERRCODE = '28000';
  END IF;

  v_store_id := papelemi_private.resolve_request_store_id(NULL);
  PERFORM set_config('app.current_store_id', v_store_id::text, TRUE);
  v_already_admin := papelemi_private.has_store_role(v_uid, 'admin', v_store_id);
  IF v_already_admin THEN
    RETURN jsonb_build_object('success', true, 'already_admin', true);
  END IF;

  SELECT email INTO v_email FROM papelemi_engine.profiles WHERE id = v_uid;

  SELECT id INTO v_pending_id
    FROM papelemi_engine.admin_access_requests
   WHERE store_id = v_store_id AND user_id = v_uid AND status = 'pending'
   LIMIT 1;
  IF v_pending_id IS NOT NULL THEN
    RAISE EXCEPTION 'Sua solicitação ainda está em análise pela administração.'
      USING ERRCODE = '23505', HINT = 'pending';
  END IF;

  SELECT max(requested_at) INTO v_last
    FROM papelemi_engine.admin_access_requests
   WHERE store_id = v_store_id AND user_id = v_uid;
  IF v_last IS NOT NULL AND v_last > now() - interval '24 hours' THEN
    RAISE EXCEPTION 'Você já solicitou acesso recentemente. Tente novamente em 24 horas.'
      USING ERRCODE = '23505', HINT = 'rate_limited';
  END IF;

  INSERT INTO papelemi_engine.admin_access_requests (store_id, user_id, status, requested_at, user_email_snapshot)
  VALUES (v_store_id, v_uid, 'pending', now(), v_email)
  RETURNING id INTO v_new_id;

  INSERT INTO papelemi_engine.role_promotion_audit
    (promoted_by, promoted_by_email, target_user_id, target_email, role, status, message)
  VALUES (v_uid, v_email, v_uid, v_email, 'admin', 'requested',
          'Solicitação de acesso registrada (request_id=' || v_new_id || ').');

  RETURN jsonb_build_object('success', true, 'request_id', v_new_id, 'requested_at', now());
END;
$$;

CREATE OR REPLACE FUNCTION "papelemi_engine"."reject_admin_request"("_user_id" "uuid", "_reason" "text") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'papelemi_engine', 'pg_catalog', 'public', 'pg_temp'
    AS $$
DECLARE
  v_caller uuid := auth.uid();
  v_caller_email text;
  v_target_email text;
  v_updated int;
  v_store_id uuid;
BEGIN
  IF v_caller IS NULL THEN RAISE EXCEPTION 'Não autenticado'; END IF;
  v_store_id := papelemi_private.resolve_request_store_id(NULL);
  PERFORM set_config('app.current_store_id', v_store_id::text, TRUE);
  IF NOT papelemi_private.has_store_role(v_caller, 'admin', v_store_id) THEN
    RAISE EXCEPTION 'Apenas administradores da loja podem reprovar solicitações';
  END IF;
  IF _reason IS NULL OR length(trim(_reason)) < 3 THEN
    RAISE EXCEPTION 'Informe um motivo de pelo menos 3 caracteres';
  END IF;

  SELECT email INTO v_caller_email FROM papelemi_engine.profiles WHERE id = v_caller;
  SELECT email INTO v_target_email FROM papelemi_engine.profiles WHERE id = _user_id;
  IF v_target_email IS NULL THEN
    RAISE EXCEPTION 'Usuário não encontrado';
  END IF;

  UPDATE papelemi_engine.admin_access_requests
     SET status = 'denied',
         reviewed_at = now(),
         reviewed_by = v_caller,
         reviewed_by_email = v_caller_email,
         rejection_reason = trim(_reason),
         updated_at = now()
   WHERE store_id = v_store_id AND user_id = _user_id AND status = 'pending';
  GET DIAGNOSTICS v_updated = ROW_COUNT;

  INSERT INTO papelemi_engine.role_promotion_audit
    (promoted_by, promoted_by_email, target_user_id, target_email, role, status, message)
  VALUES (v_caller, v_caller_email, _user_id, v_target_email, 'admin', 'rejected',
          'Solicitação reprovada. Motivo: ' || trim(_reason));

  RETURN jsonb_build_object('success', true, 'updated', v_updated);
END;
$$;

CREATE OR REPLACE FUNCTION "papelemi_engine"."track_pageview"("_visitor_id" "text", "_session_id" "uuid", "_path" "text", "_title" "text", "_product_slug" "text", "_referrer" "text", "_from_path" "text" DEFAULT NULL::"text", "_cta_id" "text" DEFAULT NULL::"text", "_event_type" "text" DEFAULT 'pageview'::"text") RETURNS "uuid"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'papelemi_engine', 'pg_catalog', 'public', 'pg_temp'
    AS $$
DECLARE
  v_product_id uuid;
  v_store_id uuid;
  v_step       int;
  v_id         uuid;
BEGIN
  v_store_id := papelemi_private.resolve_request_store_id(NULL);
  PERFORM set_config('app.current_store_id', v_store_id::text, TRUE);
  IF _visitor_id IS NULL OR length(_visitor_id) = 0 OR length(_visitor_id) > 64 THEN
    RAISE EXCEPTION 'invalid_visitor_id';
  END IF;
  IF _path IS NULL OR length(_path) = 0 THEN
    RAISE EXCEPTION 'invalid_path';
  END IF;

  IF _product_slug IS NOT NULL AND length(_product_slug) > 0 THEN
    SELECT id INTO v_product_id FROM papelemi_engine.products WHERE store_id = v_store_id AND slug = _product_slug LIMIT 1;
  END IF;

  SELECT coalesce(max(step_index), 0) + 1
    INTO v_step
    FROM papelemi_engine.visitor_pageviews
   WHERE store_id = v_store_id AND visitor_id = _visitor_id;

  INSERT INTO papelemi_engine.visitor_pageviews(
    store_id, visitor_id, session_id, path, title, product_id, referrer,
    step_index, from_path, cta_id, event_type
  ) VALUES (
    v_store_id, _visitor_id, _session_id,
    left(_path, 500),
    left(coalesce(_title,''), 300),
    v_product_id,
    left(coalesce(_referrer,''), 500),
    v_step,
    left(coalesce(_from_path,''), 500),
    left(coalesce(_cta_id,''), 120),
    coalesce(nullif(_event_type,''), 'pageview')
  )
  RETURNING id INTO v_id;

  UPDATE papelemi_engine.visitors
     SET total_pageviews = total_pageviews + 1,
         last_seen_at    = now()
   WHERE store_id = v_store_id AND visitor_id = _visitor_id;

  RETURN v_id;
END;
$$;

CREATE OR REPLACE FUNCTION "papelemi_engine"."track_heartbeat"("_visitor_id" "text", "_pageview_id" "uuid", "_delta_seconds" integer, "_scroll_depth" integer) RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'papelemi_engine', 'pg_catalog', 'public', 'pg_temp'
    AS $$
DECLARE
  v_delta  int := greatest(0, least(coalesce(_delta_seconds, 0), 3600));
  v_scroll int := CASE
    WHEN _scroll_depth IS NULL THEN NULL
    ELSE greatest(0, least(_scroll_depth, 100))
  END;
  v_pv_id  uuid := _pageview_id;
  v_store_id uuid;
BEGIN
  v_store_id := papelemi_private.resolve_request_store_id(NULL);
  PERFORM set_config('app.current_store_id', v_store_id::text, TRUE);
  IF _visitor_id IS NULL OR length(_visitor_id) = 0 THEN
    RAISE EXCEPTION 'invalid_visitor_id';
  END IF;
  IF v_delta = 0 THEN RETURN; END IF;

  IF v_pv_id IS NULL THEN
    SELECT id INTO v_pv_id
      FROM papelemi_engine.visitor_pageviews
     WHERE store_id = v_store_id AND visitor_id = _visitor_id
     ORDER BY viewed_at DESC
     LIMIT 1;
  END IF;

  IF v_pv_id IS NOT NULL THEN
    UPDATE papelemi_engine.visitor_pageviews
       SET time_on_page_seconds = least(time_on_page_seconds + v_delta, 86400),
           scroll_depth_pct     = greatest(coalesce(scroll_depth_pct, 0), coalesce(v_scroll, 0))
     WHERE id = v_pv_id AND store_id = v_store_id;
  END IF;

  UPDATE papelemi_engine.visitors
     SET total_time_seconds = total_time_seconds + v_delta,
         last_seen_at       = now()
   WHERE store_id = v_store_id AND visitor_id = _visitor_id;
END;
$$;

CREATE OR REPLACE FUNCTION "papelemi_engine"."track_pdp_funnel_batch"("_events" "jsonb") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'papelemi_engine', 'pg_catalog', 'public', 'pg_temp'
    AS $$
DECLARE
  v_recent int;
  v_count  int;
  v_store_id uuid;
BEGIN
  v_store_id := papelemi_private.resolve_request_store_id(NULL);
  PERFORM set_config('app.current_store_id', v_store_id::text, TRUE);
  IF _events IS NULL OR jsonb_typeof(_events) <> 'array' THEN RETURN; END IF;
  v_count := jsonb_array_length(_events);
  IF v_count = 0 OR v_count > 50 THEN RETURN; END IF;

  SELECT count(*) INTO v_recent
    FROM papelemi_engine.pdp_funnel_events
   WHERE store_id = v_store_id AND created_at > now() - interval '1 minute';
  IF v_recent > 1000 THEN RETURN; END IF;

  INSERT INTO papelemi_engine.pdp_funnel_events
    (store_id, event_name, source, product_slug, quantity, personalized, session_id, meta)
  SELECT
    v_store_id,
    left(coalesce(e->>'event_name','unknown'), 100),
    nullif(left(coalesce(e->>'source',''), 100), ''),
    nullif(left(coalesce(e->>'product_slug',''), 200), ''),
    NULLIF((e->>'quantity'),'')::int,
    NULLIF((e->>'personalized'),'')::boolean,
    nullif(left(coalesce(e->>'session_id',''), 80), ''),
    CASE WHEN e ? 'meta' AND jsonb_typeof(e->'meta') = 'object' THEN e->'meta' ELSE NULL END
  FROM jsonb_array_elements(_events) AS e;
END;
$$;

CREATE OR REPLACE FUNCTION "papelemi_engine"."record_coupon_use"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'papelemi_engine', 'pg_catalog', 'public', 'pg_temp'
    AS $$
DECLARE
  c record;
  v_discount numeric;
  v_store_id uuid;
BEGIN
  v_store_id := NEW.store_id;
  PERFORM set_config('app.current_store_id', v_store_id::text, TRUE);
  IF NEW.coupon_code IS NULL OR length(trim(NEW.coupon_code)) = 0 THEN
    RETURN NEW;
  END IF;

  SELECT * INTO c FROM papelemi_engine.coupons WHERE store_id = v_store_id AND upper(code) = upper(NEW.coupon_code) LIMIT 1;
  IF NOT FOUND OR NOT c.is_active THEN
    RETURN NEW;
  END IF;
  IF c.max_uses IS NOT NULL AND c.used_count >= c.max_uses THEN
    RETURN NEW;
  END IF;

  v_discount := COALESCE(NEW.discount_amount, 0);

  INSERT INTO papelemi_engine.coupon_uses (store_id, coupon_id, order_id, subtotal, discount_applied)
  VALUES (v_store_id, c.id, NEW.id, NEW.subtotal, v_discount);

  UPDATE papelemi_engine.coupons SET used_count = used_count + 1, updated_at = now() WHERE store_id = v_store_id AND id = c.id;

  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION "papelemi_engine"."sync_product_slugs_from_products"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'papelemi_engine', 'pg_catalog', 'public', 'pg_temp'
    AS $$
DECLARE
  v_norm     text;
  v_old_norm text;
  v_owner    uuid;
BEGIN
  PERFORM set_config('app.current_store_id', NEW.store_id::text, TRUE);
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


ALTER FUNCTION "papelemi_engine"."sync_product_slugs_from_products"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "papelemi_engine"."track_heartbeat"("_visitor_id" "text", "_pageview_id" "uuid", "_delta_seconds" integer, "_scroll_depth" integer) RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'papelemi_engine', 'pg_catalog', 'public', 'pg_temp'
    AS $$
DECLARE
  v_delta  int := greatest(0, least(coalesce(_delta_seconds, 0), 3600));
  v_scroll int := CASE
    WHEN _scroll_depth IS NULL THEN NULL
    ELSE greatest(0, least(_scroll_depth, 100))
  END;
  v_pv_id  uuid := _pageview_id;
BEGIN
  IF _visitor_id IS NULL OR length(_visitor_id) = 0 THEN
    RAISE EXCEPTION 'invalid_visitor_id';
  END IF;
  IF v_delta = 0 THEN RETURN; END IF;

  IF v_pv_id IS NULL THEN
    SELECT id INTO v_pv_id
      FROM papelemi_engine.visitor_pageviews
     WHERE visitor_id = _visitor_id
     ORDER BY viewed_at DESC
     LIMIT 1;
  END IF;

  IF v_pv_id IS NOT NULL THEN
    UPDATE papelemi_engine.visitor_pageviews
       SET time_on_page_seconds = least(time_on_page_seconds + v_delta, 86400),
           scroll_depth_pct     = greatest(coalesce(scroll_depth_pct, 0), coalesce(v_scroll, 0))
     WHERE id = v_pv_id;
  END IF;

  UPDATE papelemi_engine.visitors
     SET total_time_seconds = total_time_seconds + v_delta,
         last_seen_at       = now()
   WHERE visitor_id = _visitor_id;
END;
$$;

CREATE OR REPLACE FUNCTION "papelemi_engine"."auto_create_redirect_on_slug_change"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'papelemi_engine', 'pg_catalog', 'public', 'pg_temp'
    AS $$
DECLARE
  v_prefix text;
  v_from text;
  v_to text;
BEGIN
  PERFORM set_config('app.current_store_id', NEW.store_id::text, TRUE);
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

CREATE OR REPLACE FUNCTION "papelemi_engine"."track_product_version"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'papelemi_engine', 'pg_catalog', 'public', 'pg_temp'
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

CREATE OR REPLACE FUNCTION "papelemi_engine"."bump_search_cache_version"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'papelemi_engine', 'pg_catalog', 'public', 'pg_temp'
    AS $$
BEGIN
  PERFORM set_config('app.current_store_id', COALESCE(NEW.store_id, OLD.store_id)::text, TRUE);
  INSERT INTO papelemi_engine.store_settings (store_id, key, value, updated_at)
  VALUES (COALESCE(NEW.store_id, OLD.store_id), 'search_cache_version', jsonb_build_object('version', extract(epoch from now())::bigint, 'source', TG_TABLE_NAME), now())
  ON CONFLICT (store_id, key) DO UPDATE
    SET value = jsonb_build_object('version', extract(epoch from now())::bigint, 'source', TG_TABLE_NAME),
        updated_at = now();
  RETURN NULL;
END;
$$;

CREATE OR REPLACE FUNCTION "papelemi_engine"."mark_sitemap_dirty"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'papelemi_engine', 'pg_catalog', 'public', 'pg_temp'
    AS $$
BEGIN
  PERFORM set_config('app.current_store_id', COALESCE(NEW.store_id, OLD.store_id)::text, TRUE);
  INSERT INTO papelemi_engine.store_settings (store_id, key, value, updated_at)
  VALUES (
    COALESCE(NEW.store_id, OLD.store_id),
    'sitemap_dirty',
    jsonb_build_object('dirty', true, 'marked_at', now(), 'source', TG_TABLE_NAME),
    now()
  )
  ON CONFLICT (store_id, key) DO UPDATE
    SET value = jsonb_build_object('dirty', true, 'marked_at', now(), 'source', TG_TABLE_NAME),
        updated_at = now();
  RETURN NULL;
END;
$$;

CREATE OR REPLACE FUNCTION "papelemi_engine"."log_search"("_q" "text", "_result_count" integer, "_suggestion" "text" DEFAULT NULL::"text") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'papelemi_engine', 'pg_catalog', 'public', 'pg_temp'
    AS $$
DECLARE
  v_norm   text;
  v_recent int;
  v_store_id uuid;
BEGIN
  v_store_id := papelemi_private.resolve_request_store_id(NULL);
  PERFORM set_config('app.current_store_id', v_store_id::text, TRUE);
  v_norm := trim(regexp_replace(lower(public.unaccent(coalesce(_q, ''))), '\s+', ' ', 'g'));
  IF v_norm = '' OR length(v_norm) < 2 THEN RETURN; END IF;

  SELECT count(*) INTO v_recent
    FROM papelemi_engine.search_query_log
   WHERE store_id = v_store_id AND created_at > now() - interval '1 minute';
  IF v_recent > 1000 THEN RETURN; END IF;  -- circuit-breaker silencioso

  INSERT INTO papelemi_engine.search_query_log (store_id, term_raw, term_normalized, result_count, suggestion)
  VALUES (v_store_id,
    left(coalesce(_q,''), 200),
    left(v_norm, 200),
    greatest(coalesce(_result_count, 0), 0),
    nullif(_suggestion, '')
  );
END;
$$;

CREATE OR REPLACE FUNCTION "papelemi_engine"."migrate_visitor_to_customer"("_visitor_id" "uuid") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'papelemi_engine', 'pg_catalog', 'public', 'pg_temp'
    AS $$
DECLARE
  v_caller uuid := auth.uid();
  v_caller_email text;
  v record;
  v_existing uuid;
  v_new_id uuid;
  v_name text;
  v_notes text;
  v_store_id uuid;
BEGIN
  IF v_caller IS NULL THEN RAISE EXCEPTION 'forbidden'; END IF;
  v_store_id := papelemi_private.resolve_request_store_id(NULL);
  PERFORM set_config('app.current_store_id', v_store_id::text, TRUE);
  IF NOT papelemi_private.has_store_role(v_caller, 'admin', v_store_id) THEN
    RAISE EXCEPTION 'forbidden';
  END IF;
  SELECT email INTO v_caller_email FROM papelemi_engine.profiles WHERE id = v_caller;

  SELECT * INTO v FROM papelemi_engine.visitors WHERE id = _visitor_id AND store_id = v_store_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'visitor não encontrado'; END IF;

  IF coalesce(trim(v.whatsapp_phone),'') <> '' THEN
    SELECT id INTO v_existing FROM papelemi_engine.customers
      WHERE store_id = v_store_id
        AND regexp_replace(coalesce(whatsapp,''),'\D','','g')
          = regexp_replace(v.whatsapp_phone,'\D','','g')
      LIMIT 1;
  END IF;

  IF v_existing IS NOT NULL THEN
    UPDATE papelemi_engine.visitors SET customer_id = v_existing WHERE id = _visitor_id AND store_id = v_store_id;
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

  UPDATE papelemi_engine.visitors SET customer_id = v_new_id WHERE id = _visitor_id AND store_id = v_store_id;

  INSERT INTO papelemi_engine.contact_migration_audit
    (source_kind, source_id, target_customer_id, target_whatsapp, status, message, performed_by, performed_by_email)
  VALUES ('visitor', _visitor_id::text, v_new_id, v.whatsapp_phone, 'success',
          'Cliente criado a partir de visitante', v_caller, v_caller_email);

  RETURN jsonb_build_object('success',true,'customer_id',v_new_id,'created',true);
END $$;


ALTER FUNCTION "papelemi_engine"."migrate_visitor_to_customer"("_visitor_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "papelemi_engine"."normalize_phone_digits"("_v" "text") RETURNS "text"
    LANGUAGE "sql" IMMUTABLE
    SET "search_path" TO 'papelemi_engine', 'pg_catalog', 'public', 'pg_temp'
    AS $$
  SELECT NULLIF(regexp_replace(coalesce(_v,''), '\D', '', 'g'), '')
$$;

CREATE OR REPLACE FUNCTION "papelemi_engine"."create_order_with_items"(_order jsonb, _items jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY INVOKER
SET "search_path" TO 'papelemi_engine', 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
  new_order_id uuid;
  new_order_code text;
  v_request_id uuid;
  v_store_id uuid;
  v_request_hash text;
  v_existing record;
  item_count integer;
  v_coupon_code text;
  v_coupon record;
  v_subtotal numeric := 0;
  v_discount numeric := 0;
  v_shipping numeric := 0;
  v_total numeric := 0;
  v_expected_subtotal numeric;
  v_expected_discount numeric;
  v_expected_shipping numeric;
  v_expected_total numeric;
  v_email text;
  v_customer_name text;
  v_phone text;
  v_address_cep text;
  v_address_street text;
  v_address_number text;
  v_address_complement text;
  v_address_neighborhood text;
  v_address_city text;
  v_address_state text;
  v_shipping_method text;
  v_shipping_company text;
  v_shipping_days text;
  v_customer_notes text;
  v_shipping_snapshot jsonb;
  v_privacy_at timestamptz;
  v_customer_id uuid;
  v_item jsonb;
  v_qty integer;
  v_price numeric;
  v_expected_unit_price numeric;
  v_product_id uuid;
  v_product_name text;
  v_product_image text;
  v_personalization text;
  v_personalization_data jsonb;
  v_slug text;
  v_items jsonb := '[]'::jsonb;
BEGIN
  IF _order IS NULL OR _items IS NULL OR COALESCE(jsonb_typeof(_items), '') <> 'array' THEN
    RAISE EXCEPTION 'Missing order or invalid items';
  END IF;

  v_store_id := papelemi_private.resolve_request_store_id(
    NULLIF(_order->>'store_id', '')::uuid
  );
  PERFORM set_config('app.current_store_id', v_store_id::text, TRUE);

  item_count := jsonb_array_length(_items);
  IF item_count = 0 OR item_count > 200 THEN
    RAISE EXCEPTION 'Invalid items count';
  END IF;

  v_request_id := NULLIF(_order->>'request_id', '')::uuid;
  v_request_hash := NULLIF(lower(_order->>'request_hash'), '');
  v_privacy_at := NULLIF(_order->>'privacy_consent_at', '')::timestamptz;

  IF v_request_id IS NOT NULL THEN
    IF v_request_hash IS NULL OR length(v_request_hash) <> 64
       OR translate(v_request_hash, '0123456789abcdef', '') <> '' THEN
      RAISE EXCEPTION 'Invalid request hash';
    END IF;
    IF COALESCE((_order->>'accepted_privacy')::boolean, false) IS NOT TRUE OR v_privacy_at IS NULL THEN
      RAISE EXCEPTION 'Privacy consent is required';
    END IF;

    PERFORM pg_advisory_xact_lock(hashtextextended(v_store_id::text || ':' || v_request_id::text, 0));
    SELECT * INTO v_existing
      FROM "papelemi_engine"."orders"
     WHERE store_id = v_store_id AND request_id = v_request_id
     FOR UPDATE;

    IF FOUND THEN
      IF v_existing.request_hash IS DISTINCT FROM v_request_hash THEN
        RAISE EXCEPTION 'ORDER_REQUEST_CONFLICT';
      END IF;
      RETURN jsonb_build_object(
        'id', v_existing.id,
        'order_code', v_existing.order_code,
        'subtotal', v_existing.subtotal,
        'discount_amount', v_existing.discount_amount,
        'shipping_price', v_existing.shipping_price,
        'total', v_existing.total,
        'duplicate', true
      );
    END IF;
  END IF;

  v_customer_name := trim(COALESCE(_order->>'customer_name', ''));
  v_email := lower(trim(COALESCE(_order->>'customer_email', '')));
  v_phone := NULLIF(trim(COALESCE(_order->>'customer_phone', '')), '');
  v_address_cep := regexp_replace(COALESCE(_order->>'address_cep', ''), '\D', '', 'g');
  v_address_street := trim(COALESCE(_order->>'address_street', ''));
  v_address_number := trim(COALESCE(_order->>'address_number', ''));
  v_address_complement := NULLIF(trim(COALESCE(_order->>'address_complement', '')), '');
  v_address_neighborhood := trim(COALESCE(_order->>'address_neighborhood', ''));
  v_address_city := trim(COALESCE(_order->>'address_city', ''));
  v_address_state := upper(trim(COALESCE(_order->>'address_state', '')));
  v_shipping_method := NULLIF(trim(COALESCE(_order->>'shipping_method', '')), '');
  v_shipping_company := NULLIF(trim(COALESCE(_order->>'shipping_company', '')), '');
  v_shipping_days := NULLIF(trim(COALESCE(_order->>'shipping_days', '')), '');
  v_customer_notes := left(COALESCE(_order->>'customer_notes', ''), 1000);
  v_shipping_snapshot := CASE
    WHEN jsonb_typeof(_order->'shipping_snapshot') = 'object' THEN _order->'shipping_snapshot'
    ELSE '{}'::jsonb
  END;
  v_coupon_code := NULLIF(upper(trim(COALESCE(_order->>'coupon_code', ''))), '');
  v_shipping := round(COALESCE(NULLIF(_order->>'shipping_price', '')::numeric, 0), 2);
  v_expected_subtotal := NULLIF(_order->>'expected_subtotal', '')::numeric;
  v_expected_discount := NULLIF(_order->>'expected_discount', '')::numeric;
  v_expected_shipping := NULLIF(_order->>'expected_shipping', '')::numeric;
  v_expected_total := NULLIF(_order->>'expected_total', '')::numeric;
  new_order_code := NULLIF(trim(COALESCE(_order->>'order_code', '')), '');

  IF length(v_customer_name) < 2 OR length(v_customer_name) > 200
     OR position('@' in v_email) <= 1
     OR position('@' in split_part(v_email, '@', 2)) > 0
     OR position('.' in split_part(v_email, '@', 2)) <= 1
     OR length(v_email) > 320
     OR length(COALESCE(v_phone, '')) > 40 THEN
    RAISE EXCEPTION 'Invalid customer fields';
  END IF;

  IF length(v_address_cep) <> 8
     OR length(v_address_street) < 2
     OR length(v_address_street) > 120
     OR length(v_address_number) = 0
     OR length(v_address_number) > 20
     OR length(v_address_complement) > 80
     OR length(v_address_neighborhood) < 2
     OR length(v_address_neighborhood) > 80
     OR length(v_address_city) < 2
     OR length(v_address_city) > 80
     OR length(v_address_state) <> 2
     OR v_address_state ~ '[^A-Z]' THEN
    RAISE EXCEPTION 'Invalid delivery address';
  END IF;

  IF v_shipping_method IS NULL OR length(v_shipping_method) > 120
     OR length(COALESCE(v_shipping_company, '')) > 120
     OR length(COALESCE(v_shipping_days, '')) > 120
     OR v_shipping < 0 THEN
    RAISE EXCEPTION 'Invalid shipping details';
  END IF;

  IF new_order_code IS NULL THEN
    new_order_code := 'PL-' || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 24));
  END IF;
  IF length(new_order_code) < 4 OR length(new_order_code) > 32 OR new_order_code ~ '[^A-Za-z0-9-]' THEN
    RAISE EXCEPTION 'Invalid order_code format';
  END IF;

  FOR v_item IN SELECT value FROM jsonb_array_elements(_items) AS e(value) LOOP
    v_qty := COALESCE(NULLIF(v_item->>'quantity', '')::integer, 0);
    v_slug := trim(COALESCE(v_item->>'product_slug', ''));
    v_personalization := COALESCE(v_item->>'personalization', '');
    v_personalization_data := CASE
      WHEN jsonb_typeof(v_item->'personalization_data') = 'object' THEN v_item->'personalization_data'
      ELSE '{}'::jsonb
    END;
    v_expected_unit_price := NULLIF(v_item->>'unit_price', '')::numeric;

    IF v_qty <= 0 OR v_qty > 10000 THEN
      RAISE EXCEPTION 'Invalid item quantity';
    END IF;
    IF length(v_personalization) > 1000 THEN
      RAISE EXCEPTION 'Personalization too long';
    END IF;
    IF length(v_slug) = 0 OR length(v_slug) > 300 THEN
      RAISE EXCEPTION 'Invalid product on item';
    END IF;

    v_product_id := NULL;
    v_price := NULL;
    v_product_name := NULL;

    SELECT p.id, p.price, p.name
      INTO v_product_id, v_price, v_product_name
      FROM "papelemi_engine"."products" p
      JOIN "papelemi_engine"."categories" c
        ON c.id = p.category_id AND c.store_id = p.store_id
     WHERE p.store_id = v_store_id
       AND p.slug = v_slug
       AND p.is_active IS TRUE
       AND c.is_draft IS FALSE
       AND c.is_indexed IS TRUE
     LIMIT 1
     FOR SHARE OF p;

    IF NOT FOUND THEN
      SELECT p.id, p.price, p.name
        INTO v_product_id, v_price, v_product_name
        FROM "papelemi_engine"."product_slugs" s
        JOIN "papelemi_engine"."products" p
          ON p.id = s.product_id AND p.store_id = s.store_id
        JOIN "papelemi_engine"."categories" c
          ON c.id = p.category_id AND c.store_id = p.store_id
       WHERE s.store_id = v_store_id
         AND p.store_id = v_store_id
         AND lower(s.slug) = lower(v_slug)
         AND p.is_active IS TRUE
         AND c.is_draft IS FALSE
         AND c.is_indexed IS TRUE
       LIMIT 1
       FOR SHARE OF p;
    END IF;

    IF v_product_id IS NULL OR v_price IS NULL OR v_price < 0 THEN
      RAISE EXCEPTION 'Produto indisponível no catálogo';
    END IF;
    IF v_expected_unit_price IS NOT NULL AND abs(v_price - v_expected_unit_price) > 0.01 THEN
      RAISE EXCEPTION 'PRICE_CHANGED: item price changed';
    END IF;

    v_product_image := NULLIF(left(COALESCE(v_item->>'product_image', ''), 1000), '');
    v_subtotal := v_subtotal + (v_price * v_qty);
    v_items := v_items || jsonb_build_array(jsonb_build_object(
      'product_name', v_product_name,
      'product_slug', v_slug,
      'product_image', v_product_image,
      'quantity', v_qty,
      'unit_price', v_price,
      'line_total', round(v_price * v_qty, 2),
      'personalization', v_personalization,
      'personalization_data', v_personalization_data
    ));
  END LOOP;

  v_subtotal := round(v_subtotal, 2);
  IF v_subtotal > 1000000 THEN
    RAISE EXCEPTION 'Unrealistic order total';
  END IF;

  v_discount := 0;
  IF v_coupon_code IS NOT NULL THEN
    SELECT * INTO v_coupon
      FROM "papelemi_engine"."coupons"
     WHERE store_id = v_store_id AND upper(code) = v_coupon_code
     FOR UPDATE;

    IF NOT FOUND OR NOT v_coupon.is_active THEN
      RAISE EXCEPTION 'Cupom inválido ou inativo';
    END IF;
    IF v_coupon.valid_from IS NOT NULL AND now() < v_coupon.valid_from THEN
      RAISE EXCEPTION 'Cupom ainda não disponível';
    END IF;
    IF v_coupon.valid_until IS NOT NULL AND now() > v_coupon.valid_until THEN
      RAISE EXCEPTION 'Cupom expirado';
    END IF;
    IF v_coupon.max_uses IS NOT NULL AND COALESCE(v_coupon.used_count, 0) >= v_coupon.max_uses THEN
      RAISE EXCEPTION 'Cupom esgotado';
    END IF;
    IF v_subtotal < COALESCE(v_coupon.min_subtotal, 0) THEN
      RAISE EXCEPTION 'Valor mínimo não atingido para o cupom';
    END IF;

    IF v_coupon.discount_type = 'percent' THEN
      v_discount := round((v_subtotal * v_coupon.discount_value / 100)::numeric, 2);
    ELSE
      v_discount := LEAST(v_coupon.discount_value, v_subtotal);
    END IF;
    v_discount := GREATEST(0, LEAST(v_discount, v_subtotal));
  END IF;

  v_total := GREATEST(0, round(v_subtotal - v_discount + v_shipping, 2));

  IF v_expected_subtotal IS NOT NULL AND abs(v_subtotal - v_expected_subtotal) > 0.01 THEN
    RAISE EXCEPTION 'PRICE_CHANGED: subtotal changed';
  END IF;
  IF v_expected_discount IS NOT NULL AND abs(v_discount - v_expected_discount) > 0.01 THEN
    RAISE EXCEPTION 'PRICE_CHANGED: discount changed';
  END IF;
  IF v_expected_shipping IS NOT NULL AND abs(v_shipping - v_expected_shipping) > 0.01 THEN
    RAISE EXCEPTION 'PRICE_CHANGED: shipping changed';
  END IF;
  IF v_expected_total IS NOT NULL AND abs(v_total - v_expected_total) > 0.01 THEN
    RAISE EXCEPTION 'PRICE_CHANGED: total changed';
  END IF;

  INSERT INTO "papelemi_engine"."customers" (
    store_id, name, email, email_normalized, phone, whatsapp, city, state, source, status, updated_at
  ) VALUES (
    v_store_id, v_customer_name, v_email, v_email, v_phone, v_phone, v_address_city, v_address_state, 'storefront', 'active', now()
  )
  ON CONFLICT (store_id, email_normalized) WHERE email_normalized IS NOT NULL
  DO UPDATE SET
    name = EXCLUDED.name,
    email = EXCLUDED.email,
    phone = EXCLUDED.phone,
    whatsapp = EXCLUDED.whatsapp,
    city = EXCLUDED.city,
    state = EXCLUDED.state,
    source = 'storefront',
    status = 'active',
    updated_at = now()
  RETURNING id INTO v_customer_id;

  INSERT INTO "papelemi_engine"."orders" (
    store_id, order_code, customer_id, customer_name, customer_email, customer_phone,
    address_cep, address_street, address_number, address_complement,
    address_neighborhood, address_city, address_state,
    shipping_method, shipping_company, shipping_days, shipping_price,
    subtotal, total, status, coupon_code, discount_amount,
    request_id, request_hash, accepted_privacy, privacy_consent_at,
    source, customer_notes, shipping_snapshot, payment_method
  ) VALUES (
    v_store_id, new_order_code, v_customer_id, v_customer_name, v_email, v_phone,
    v_address_cep, v_address_street, v_address_number, v_address_complement,
    v_address_neighborhood, v_address_city, v_address_state,
    v_shipping_method, v_shipping_company, v_shipping_days, v_shipping,
    v_subtotal, v_total, 'pending', v_coupon_code, v_discount,
    v_request_id, v_request_hash, COALESCE((_order->>'accepted_privacy')::boolean, false), v_privacy_at,
    COALESCE(NULLIF(_order->>'source', ''), 'storefront'), v_customer_notes, v_shipping_snapshot,
    NULLIF(_order->>'payment_method', '')
  )
  ON CONFLICT (store_id, request_id) WHERE request_id IS NOT NULL DO NOTHING
  RETURNING id, order_code INTO new_order_id, new_order_code;

  IF new_order_id IS NULL THEN
    SELECT * INTO v_existing
      FROM "papelemi_engine"."orders"
     WHERE store_id = v_store_id AND request_id = v_request_id
     FOR UPDATE;
    IF NOT FOUND OR v_existing.request_hash IS DISTINCT FROM v_request_hash THEN
      RAISE EXCEPTION 'ORDER_REQUEST_CONFLICT';
    END IF;
    RETURN jsonb_build_object(
      'id', v_existing.id,
      'order_code', v_existing.order_code,
      'subtotal', v_existing.subtotal,
      'discount_amount', v_existing.discount_amount,
      'shipping_price', v_existing.shipping_price,
      'total', v_existing.total,
      'duplicate', true
    );
  END IF;

  INSERT INTO "papelemi_engine"."order_items" (
    store_id, order_id, product_name, product_slug, product_image, quantity, unit_price,
    personalization, line_total, personalization_data
  )
  SELECT
    v_store_id,
    new_order_id,
    item->>'product_name',
    item->>'product_slug',
    item->>'product_image',
    (item->>'quantity')::integer,
    (item->>'unit_price')::numeric,
    item->>'personalization',
    (item->>'line_total')::numeric,
    COALESCE(item->'personalization_data', '{}'::jsonb)
  FROM jsonb_array_elements(v_items) AS item;

  IF v_coupon_code IS NOT NULL THEN
    INSERT INTO "papelemi_engine"."coupon_uses" (store_id, coupon_id, order_id, subtotal, discount_applied)
    VALUES (v_store_id, v_coupon.id, new_order_id, v_subtotal, v_discount);

    UPDATE "papelemi_engine"."coupons"
       SET used_count = used_count + 1, updated_at = now()
     WHERE store_id = v_store_id AND id = v_coupon.id;
  END IF;

  RETURN jsonb_build_object(
    'id', new_order_id,
    'order_code', new_order_code,
    'subtotal', v_subtotal,
    'discount_amount', v_discount,
    'shipping_price', v_shipping,
    'total', v_total,
    'duplicate', false,
    'items', v_items
  );
END;
$function$

CREATE OR REPLACE FUNCTION papelemi_engine.approve_catalog_security(
    _scan_id UUID,
    _reason TEXT
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = papelemi_engine, papelemi_private, pg_catalog, public, auth, pg_temp
AS $
DECLARE
    v_user_id UUID := auth.uid();
    v_store_id UUID;
BEGIN
    IF v_user_id IS NULL THEN
        RAISE EXCEPTION 'Admin access required' USING ERRCODE = '42501';
    END IF;

    v_store_id := papelemi_private.resolve_request_store_id(NULL);
    PERFORM set_config('app.current_store_id', v_store_id::TEXT, TRUE);

    IF NOT papelemi_private.has_store_role(v_user_id, 'admin', v_store_id) THEN
        RAISE EXCEPTION 'Admin access required' USING ERRCODE = '42501';
    END IF;

    IF _reason IS NULL OR length(btrim(_reason)) < 10 THEN
        RAISE EXCEPTION 'Provide a detailed approval reason';
    END IF;

    IF _scan_id IS NULL
       OR _scan_id IS DISTINCT FROM papelemi_engine.unresolved_catalog_security_scan() THEN
        RAISE EXCEPTION 'Blocking scan changed, refresh first';
    END IF;

    INSERT INTO papelemi_engine.catalog_security_approvals (
        store_id, scan_id, approved_by, reason
    )
    VALUES (v_store_id, _scan_id, v_user_id, btrim(_reason))
    ON CONFLICT (store_id, scan_id) DO NOTHING;
END;
$;

CREATE OR REPLACE FUNCTION papelemi_engine.rebuild_media_inventory_internal()
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = papelemi_engine, pg_catalog, public, storage, pg_temp
AS $
DECLARE
    v_base TEXT := 'https://gpdpfoxpbferjwbppcmb.supabase.co/storage/v1/object/public/';
    v_active INTEGER;
    v_archived INTEGER;
    v_missing INTEGER;
    v_total INTEGER;
BEGIN
    CREATE TEMP TABLE _refs ON COMMIT DROP AS
    WITH refs AS (
        SELECT p.store_id, 'product'::TEXT et, p.id::TEXT eid, 'images'::TEXT fld, img AS url
          FROM papelemi_engine.products p, unnest(p.images) img
         WHERE img IS NOT NULL
        UNION ALL
        SELECT o.store_id, 'occasion', o.id::TEXT, 'image_url', o.image_url
          FROM papelemi_engine.occasions o WHERE o.image_url IS NOT NULL
        UNION ALL
        SELECT c.store_id, 'category', c.id::TEXT, 'image_url', c.image_url
          FROM papelemi_engine.categories c WHERE c.image_url IS NOT NULL
        UNION ALL
        SELECT h.store_id, 'hero_slide', h.id::TEXT, 'image_url', h.image_url
          FROM papelemi_engine.hero_slides h WHERE h.image_url IS NOT NULL
        UNION ALL
        SELECT h.store_id, 'hero_slide', h.id::TEXT, 'image_desktop_url', h.image_desktop_url
          FROM papelemi_engine.hero_slides h WHERE h.image_desktop_url IS NOT NULL
        UNION ALL
        SELECT h.store_id, 'hero_slide', h.id::TEXT, 'image_mobile_url', h.image_mobile_url
          FROM papelemi_engine.hero_slides h WHERE h.image_mobile_url IS NOT NULL
        UNION ALL
        SELECT k.store_id, 'kit', k.id::TEXT, 'image_url', k.image_url
          FROM papelemi_engine.kits k WHERE k.image_url IS NOT NULL
        UNION ALL
        SELECT s.store_id, 'segment', s.id::TEXT, 'image_url', s.image_url
          FROM papelemi_engine.segments s WHERE s.image_url IS NOT NULL
        UNION ALL
        SELECT cl.store_id, 'collection', cl.id::TEXT, 'image_url', cl.image_url
          FROM papelemi_engine.collections cl WHERE cl.image_url IS NOT NULL
        UNION ALL
        SELECT hb.store_id, 'homepage_block', hb.id::TEXT, 'image_url', hb.image_url
          FROM papelemi_engine.homepage_blocks hb WHERE hb.image_url IS NOT NULL
        UNION ALL
        SELECT bp.store_id, 'blog_post', bp.id::TEXT, 'cover_image', bp.cover_image
          FROM papelemi_engine.blog_posts bp WHERE bp.cover_image IS NOT NULL
        UNION ALL
        SELECT th.store_id, 'theme_hub', th.id::TEXT, 'hero_image_url', th.hero_image_url
          FROM papelemi_engine.theme_hubs th WHERE th.hero_image_url IS NOT NULL
        UNION ALL
        SELECT pr.store_id, 'product_review', pr.id::TEXT, 'images', img
          FROM papelemi_engine.product_reviews pr, unnest(pr.images) img
         WHERE img IS NOT NULL
    )
    SELECT
        store_id,
        et,
        eid,
        fld,
        url,
        (regexp_match(url, '/storage/v1/object/(?:public|sign)/([^/?]+)/([^?]+)'))[1] AS bucket,
        (regexp_match(url, '/storage/v1/object/(?:public|sign)/([^/?]+)/([^?]+)'))[2] AS path
    FROM refs
    WHERE url ~ '/storage/v1/object/';

    INSERT INTO papelemi_engine.media_assets AS m (
        store_id, img_ref, bucket, storage_path, public_url, content_type, size_bytes,
        entity_type, entity_id, field, ref_count, source, status, last_verified_at
    )
    SELECT
        r.store_id,
        papelemi_engine.gen_img_ref(COALESCE(r.et, 'file'), o.name),
        o.bucket_id,
        o.name,
        v_base || o.bucket_id || '/' || o.name,
        o.metadata->>'mimetype',
        NULLIF(o.metadata->>'size', '')::BIGINT,
        r.et,
        r.eid,
        r.fld,
        COALESCE(r.cnt, 0),
        'storage',
        CASE WHEN r.et IS NOT NULL THEN 'active' ELSE 'archived' END,
        now()
    FROM storage.objects o
    LEFT JOIN LATERAL (
        SELECT
            rr.store_id,
            min(rr.et) AS et,
            min(rr.eid) AS eid,
            min(rr.fld) AS fld,
            count(*)::INTEGER AS cnt
        FROM _refs rr
        WHERE rr.bucket = o.bucket_id
          AND rr.path = o.name
        GROUP BY rr.store_id

        UNION ALL

        SELECT
            (SELECT id FROM public.stores WHERE store_key = 'papelemi'),
            NULL::TEXT,
            NULL::TEXT,
            NULL::TEXT,
            0::INTEGER
        WHERE NOT EXISTS (
            SELECT 1 FROM _refs rr
             WHERE rr.bucket = o.bucket_id
               AND rr.path = o.name
        )
    ) r ON TRUE
    WHERE o.name IS NOT NULL
      AND o.name <> ''
    ON CONFLICT (store_id, bucket, storage_path) DO UPDATE
       SET public_url = EXCLUDED.public_url,
           content_type = EXCLUDED.content_type,
           size_bytes = EXCLUDED.size_bytes,
           entity_type = COALESCE(EXCLUDED.entity_type, m.entity_type),
           entity_id = COALESCE(EXCLUDED.entity_id, m.entity_id),
           field = COALESCE(EXCLUDED.field, m.field),
           ref_count = EXCLUDED.ref_count,
           source = 'storage',
           status = CASE WHEN EXCLUDED.entity_type IS NOT NULL THEN 'active' ELSE 'archived' END,
           last_verified_at = now(),
           updated_at = now();

    INSERT INTO papelemi_engine.media_assets AS m (
        store_id, img_ref, bucket, storage_path, public_url,
        entity_type, entity_id, field, source, status, last_verified_at
    )
    SELECT DISTINCT ON (r.store_id, r.bucket, r.path)
        r.store_id,
        papelemi_engine.gen_img_ref(COALESCE(r.et, 'file'), r.path),
        r.bucket,
        r.path,
        r.url,
        r.et,
        r.eid,
        r.fld,
        'storage',
        'missing',
        now()
    FROM _refs r
    LEFT JOIN storage.objects o
      ON o.bucket_id = r.bucket
     AND o.name = r.path
    WHERE o.id IS NULL
      AND r.bucket IS NOT NULL
    ORDER BY r.store_id, r.bucket, r.path
    ON CONFLICT (store_id, bucket, storage_path) DO UPDATE
       SET status = 'missing',
           last_verified_at = now(),
           updated_at = now();

    SELECT
        count(*) FILTER (WHERE status = 'active'),
        count(*) FILTER (WHERE status = 'archived'),
        count(*) FILTER (WHERE status = 'missing'),
        count(*)
    INTO v_active, v_archived, v_missing, v_total
    FROM papelemi_engine.media_assets;

    RETURN jsonb_build_object(
        'ok', TRUE,
        'total', v_total,
        'active', v_active,
        'archived', v_archived,
        'missing', v_missing,
        'ran_at', now()
    );
END;
$;

CREATE OR REPLACE FUNCTION papelemi_engine.consume_shipping_quote_rate_limit_for_store(
    _store_id UUID,
    _ip_hash TEXT,
    _window_start TIMESTAMPTZ,
    _limit INTEGER DEFAULT 20
)
RETURNS INTEGER
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = papelemi_engine, papelemi_private, pg_catalog, public, auth, pg_temp
AS $
DECLARE
    v_count INTEGER;
    v_store_id UUID;
BEGIN
    v_store_id := papelemi_private.resolve_request_store_id(_store_id);
    PERFORM set_config('app.current_store_id', v_store_id::TEXT, TRUE);

    IF _ip_hash IS NULL OR _ip_hash !~ '^[0-9a-f]{64}
 THEN
        RAISE EXCEPTION 'Invalid rate-limit fingerprint';
    END IF;

    IF _window_start IS NULL THEN
        _window_start := date_trunc('minute', now());
    ELSE
        _window_start := date_trunc('minute', _window_start);
    END IF;

    IF _limit IS NULL OR _limit < 1 OR _limit > 1000 THEN
        _limit := 20;
    END IF;

    INSERT INTO papelemi_engine.shipping_quote_rate_limits (
        store_id, ip_hash, window_start, request_count
    )
    VALUES (v_store_id, _ip_hash, _window_start, 1)
    ON CONFLICT (store_id, ip_hash, window_start)
    DO UPDATE SET request_count =
        papelemi_engine.shipping_quote_rate_limits.request_count + 1
    RETURNING request_count INTO v_count;

    RETURN v_count;
END;
$;

CREATE OR REPLACE FUNCTION papelemi_engine.consume_shipping_quote_rate_limit(
    _ip_hash TEXT,
    _window_start TIMESTAMPTZ,
    _limit INTEGER DEFAULT 20
)
RETURNS INTEGER
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = papelemi_engine, papelemi_private, pg_catalog, public, auth, pg_temp
AS $
BEGIN
    RETURN papelemi_engine.consume_shipping_quote_rate_limit_for_store(
        NULL, _ip_hash, _window_start, _limit
    );
END;
$;

REVOKE ALL ON FUNCTION
    papelemi_engine.consume_shipping_quote_rate_limit_for_store(UUID, TEXT, TIMESTAMPTZ, INTEGER)
    FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION
    papelemi_engine.consume_shipping_quote_rate_limit_for_store(UUID, TEXT, TIMESTAMPTZ, INTEGER)
    TO service_role;

REVOKE ALL ON FUNCTION
    papelemi_engine.consume_shipping_quote_rate_limit(TEXT, TIMESTAMPTZ, INTEGER)
    FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION
    papelemi_engine.consume_shipping_quote_rate_limit(TEXT, TIMESTAMPTZ, INTEGER)
    TO service_role;


COMMIT;
