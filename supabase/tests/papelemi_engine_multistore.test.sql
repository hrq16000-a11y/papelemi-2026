-- ARQUIVO 5: 20261202120400_tenantize_seed_and_tests.sql
BEGIN;

CREATE EXTENSION IF NOT EXISTS pgtap WITH SCHEMA extensions;

DO $$
DECLARE
    v_store_a UUID;
    v_admin_a CONSTANT UUID := 'b14b0000-0000-4000-8000-000000000007';
    v_mixed_user CONSTANT UUID := 'b14b0000-0000-4000-8000-000000000008';

    v_store_b CONSTANT UUID :=
        'b14b0000-0000-4000-8000-000000000001';

    v_admin_b CONSTANT UUID :=
        'b14b0000-0000-4000-8000-000000000002';

    v_platform_admin CONSTANT UUID :=
        'b14b0000-0000-4000-8000-000000000003';

    v_unassociated CONSTANT UUID :=
        'b14b0000-0000-4000-8000-000000000004';

    v_customer_b CONSTANT UUID :=
        'b14b0000-0000-4000-8000-000000000005';

    v_order_b CONSTANT UUID :=
        'b14b0000-0000-4000-8000-000000000006';

    v_category_ids UUID[] := ARRAY[
        'b14b0000-0000-4000-8000-000000000101'::UUID,
        'b14b0000-0000-4000-8000-000000000102'::UUID,
        'b14b0000-0000-4000-8000-000000000103'::UUID
    ];

    v_product_ids UUID[] := ARRAY[
        'b14b0000-0000-4000-8000-000000000201'::UUID,
        'b14b0000-0000-4000-8000-000000000202'::UUID,
        'b14b0000-0000-4000-8000-000000000203'::UUID
    ];

    v_source_category UUID;
    v_source_product UUID;
    v_source_order UUID;

    v_slug_a TEXT;
    i INTEGER;

BEGIN

    SELECT id
      INTO v_store_a
      FROM public.stores
     WHERE store_key = 'papelemi';

    IF v_store_a IS NULL THEN
        RAISE EXCEPTION 'Loja A não encontrada';
    END IF;

    -- Fresh local replay has no real admin: create synthetic A in this rollback-only fixture.
    SELECT id
      INTO v_source_category
      FROM papelemi_engine.categories
     WHERE store_id = v_store_a
     ORDER BY id
     LIMIT 1;

    SELECT id, slug
      INTO v_source_product, v_slug_a
      FROM papelemi_engine.products
     WHERE store_id = v_store_a
     ORDER BY id
     LIMIT 1;

    IF v_source_category IS NULL
       OR v_source_product IS NULL THEN

        RAISE EXCEPTION
            'R14 TESTE: produto ou categoria original não encontrado';

    END IF;

    INSERT INTO public.stores (
        id,
        store_key,
        name,
        primary_domain,
        is_active
    )
    VALUES (
        v_store_b,
        'r14-test-b',
        'R14 Loja B — Teste',
        'r14-test-b.invalid',
        TRUE
    )
    ON CONFLICT (store_key) DO NOTHING;

    IF NOT EXISTS (
        SELECT 1
          FROM public.stores
         WHERE id = v_store_b
           AND store_key = 'r14-test-b'
    ) THEN

        RAISE EXCEPTION
            'R14 TESTE: conflito no registro sintético da Loja B';

    END IF;

    INSERT INTO auth.users (
        id,
        aud,
        role,
        email,
        encrypted_password,
        email_confirmed_at,
        raw_app_meta_data,
        raw_user_meta_data,
        created_at,
        updated_at
    )
    VALUES
    (
        v_admin_a, 'authenticated', 'authenticated', 'r14-admin-a@example.invalid',
        '', now(), '{}'::JSONB, '{"test":"r14"}'::JSONB, now(), now()
    ),
    (
        v_mixed_user, 'authenticated', 'authenticated', 'r14-mixed-role@example.invalid',
        '', now(), '{}'::JSONB, '{"test":"r14"}'::JSONB, now(), now()
    ),
    (
        v_admin_b,
        'authenticated',
        'authenticated',
        'r14-admin-b@example.invalid',
        '',
        now(),
        '{}'::JSONB,
        '{"test":"r14"}'::JSONB,
        now(),
        now()
    ),
    (
        v_platform_admin,
        'authenticated',
        'authenticated',
        'r14-platform-admin@example.invalid',
        '',
        now(),
        '{}'::JSONB,
        '{"test":"r14"}'::JSONB,
        now(),
        now()
    ),
    (
        v_unassociated,
        'authenticated',
        'authenticated',
        'r14-unassociated@example.invalid',
        '',
        now(),
        '{}'::JSONB,
        '{"test":"r14"}'::JSONB,
        now(),
        now()
    )
    ON CONFLICT (id) DO NOTHING;

    INSERT INTO papelemi_engine.user_roles (
        user_id,
        role,
        store_id
    )
    VALUES
        (v_admin_a, 'admin', v_store_a),
        (v_mixed_user, 'admin', v_store_a),
        (v_mixed_user, 'customer', v_store_b),
        (v_admin_b, 'admin', v_store_b),
        (v_platform_admin, 'admin', v_store_a),
        (v_platform_admin, 'admin', v_store_b)
    ON CONFLICT (store_id, user_id, role)
    DO NOTHING;

    INSERT INTO papelemi_private.platform_admins (
        user_id
    )
    VALUES (
        v_platform_admin
    )
    ON CONFLICT (user_id) DO NOTHING;

END;
$$;

CREATE OR REPLACE FUNCTION pg_temp.r14_clone_row(
    p_table REGCLASS,
    p_source_id UUID,
    p_new_id UUID,
    p_store_id UUID,
    p_slug TEXT DEFAULT NULL,
    p_label TEXT DEFAULT NULL,
    p_category_id UUID DEFAULT NULL,
    p_user_id UUID DEFAULT NULL,
    p_customer_id UUID DEFAULT NULL,
    p_product_id UUID DEFAULT NULL,
    p_email TEXT DEFAULT NULL
)
RETURNS VOID
LANGUAGE plpgsql
SET search_path =
    pg_catalog,
    papelemi_engine,
    public,
    pg_temp
AS $$
DECLARE
    v_data JSONB;
    v_column TEXT;
BEGIN

    EXECUTE format(
        'SELECT to_jsonb(t)
           FROM %s t
          WHERE t.id = $1',
        p_table
    )
    INTO v_data
    USING p_source_id;

    IF v_data IS NULL THEN
        RAISE EXCEPTION
            'R14 TESTE: registro modelo não encontrado em %',
            p_table;
    END IF;

    FOR v_column IN
        SELECT a.attname::TEXT
          FROM pg_attribute a
         WHERE a.attrelid = p_table
           AND a.attnum > 0
           AND NOT a.attisdropped
           AND (
               a.attgenerated <> ''
               OR a.attidentity <> ''
           )
    LOOP
        v_data := v_data - v_column;
    END LOOP;

    IF v_data ? 'id' THEN
        v_data := jsonb_set(
            v_data,
            '{id}',
            to_jsonb(p_new_id),
            TRUE
        );
    END IF;

    IF v_data ? 'store_id' THEN
        v_data := jsonb_set(
            v_data,
            '{store_id}',
            to_jsonb(p_store_id),
            TRUE
        );
    END IF;

    IF p_slug IS NOT NULL THEN

        IF v_data ? 'slug' THEN
            v_data := jsonb_set(
                v_data,
                '{slug}',
                to_jsonb(p_slug),
                TRUE
            );
        END IF;

        IF v_data ? 'handle' THEN
            v_data := jsonb_set(
                v_data,
                '{handle}',
                to_jsonb(p_slug),
                TRUE
            );
        END IF;

    END IF;

    IF p_label IS NOT NULL THEN

        IF v_data ? 'name' THEN
            v_data := jsonb_set(
                v_data,
                '{name}',
                to_jsonb(p_label),
                TRUE
            );
        END IF;

        IF v_data ? 'title' THEN
            v_data := jsonb_set(
                v_data,
                '{title}',
                to_jsonb(p_label),
                TRUE
            );
        END IF;

        IF v_data ? 'product_name' THEN
            v_data := jsonb_set(
                v_data,
                '{product_name}',
                to_jsonb(p_label),
                TRUE
            );
        END IF;

        IF v_data ? 'customer_name' THEN
            v_data := jsonb_set(
                v_data,
                '{customer_name}',
                to_jsonb(p_label),
                TRUE
            );
        END IF;

    END IF;

    IF p_category_id IS NOT NULL
       AND v_data ? 'category_id' THEN

        v_data := jsonb_set(
            v_data,
            '{category_id}',
            to_jsonb(p_category_id),
            TRUE
        );

    END IF;

    IF p_customer_id IS NOT NULL
       AND v_data ? 'customer_id' THEN

        v_data := jsonb_set(
            v_data,
            '{customer_id}',
            to_jsonb(p_customer_id),
            TRUE
        );

    END IF;

    IF p_product_id IS NOT NULL
       AND v_data ? 'product_id' THEN

        v_data := jsonb_set(
            v_data,
            '{product_id}',
            to_jsonb(p_product_id),
            TRUE
        );

    END IF;

    IF p_user_id IS NOT NULL THEN

        FOREACH v_column IN ARRAY ARRAY[
            'created_by',
            'updated_by',
            'created_by_user_id',
            'updated_by_user_id',
            'user_id',
            'owner_id'
        ]
        LOOP

            IF v_data ? v_column THEN
                v_data := jsonb_set(
                    v_data,
                    ARRAY[v_column],
                    to_jsonb(p_user_id),
                    TRUE
                );
            END IF;

        END LOOP;

    END IF;

    IF p_email IS NOT NULL THEN

        IF v_data ? 'email' THEN
            v_data := jsonb_set(
                v_data,
                '{email}',
                to_jsonb(p_email),
                TRUE
            );
        END IF;

        IF v_data ? 'customer_email' THEN
            v_data := jsonb_set(
                v_data,
                '{customer_email}',
                to_jsonb(p_email),
                TRUE
            );
        END IF;

    END IF;

    FOREACH v_column IN ARRAY ARRAY[
        'sku',
        'barcode',
        'external_ref',
        'order_code',
        'order_number',
        'request_id'
    ]
    LOOP

        IF v_data ? v_column THEN
            v_data := jsonb_set(
                v_data,
                ARRAY[v_column],
                to_jsonb(
                    'R14-' || p_new_id::TEXT
                ),
                TRUE
            );
        END IF;

    END LOOP;

    IF v_data ? 'created_at' THEN
        v_data := jsonb_set(
            v_data,
            '{created_at}',
            to_jsonb(now()),
            TRUE
        );
    END IF;

    IF v_data ? 'updated_at' THEN
        v_data := jsonb_set(
            v_data,
            '{updated_at}',
            to_jsonb(now()),
            TRUE
        );
    END IF;

    EXECUTE format(
        'INSERT INTO %s
         SELECT (jsonb_populate_record(NULL::%s, $1)).*',
        p_table,
        p_table
    )
    USING v_data;

END;
$$;

DO $$
DECLARE
    v_store_a UUID;
    v_store_b UUID :=
        'b14b0000-0000-4000-8000-000000000001';

    v_admin_b UUID :=
        'b14b0000-0000-4000-8000-000000000002';

    v_customer_b UUID :=
        'b14b0000-0000-4000-8000-000000000005';

    v_order_b UUID :=
        'b14b0000-0000-4000-8000-000000000006';

    v_source_category UUID;
    v_source_product UUID;
    v_slug_a TEXT;

    v_category_ids UUID[] := ARRAY[
        'b14b0000-0000-4000-8000-000000000101'::UUID,
        'b14b0000-0000-4000-8000-000000000102'::UUID,
        'b14b0000-0000-4000-8000-000000000103'::UUID
    ];

    v_product_ids UUID[] := ARRAY[
        'b14b0000-0000-4000-8000-000000000201'::UUID,
        'b14b0000-0000-4000-8000-000000000202'::UUID,
        'b14b0000-0000-4000-8000-000000000203'::UUID
    ];

    i INTEGER;

BEGIN

    SELECT id
      INTO v_store_a
      FROM public.stores
     WHERE store_key = 'papelemi';

    SELECT id
      INTO v_source_category
      FROM papelemi_engine.categories
     WHERE store_id = v_store_a
     ORDER BY id
     LIMIT 1;

    SELECT id, slug
      INTO v_source_product, v_slug_a
      FROM papelemi_engine.products
     WHERE store_id = v_store_a
     ORDER BY id
     LIMIT 1;

    FOR i IN 1..3 LOOP

        PERFORM pg_temp.r14_clone_row(
            'papelemi_engine.categories'::REGCLASS,
            v_source_category,
            v_category_ids[i],
            v_store_b,
            'r14-b-category-' || i,
            'R14 Loja B Categoria ' || i,
            NULL,
            v_admin_b
        );

    END LOOP;

    FOR i IN 1..3 LOOP

        PERFORM pg_temp.r14_clone_row(
            'papelemi_engine.products'::REGCLASS,
            v_source_product,
            v_product_ids[i],
            v_store_b,
            CASE WHEN i = 1 THEN v_slug_a ELSE 'r14-b-product-' || i END,
            'R14 Loja B Produto ' || i,
            v_category_ids[i],
            v_admin_b
        );

    END LOOP;

    INSERT INTO papelemi_engine.customers (
        id,
        store_id,
        name,
        email,
        phone,
        whatsapp,
        city,
        state,
        created_at,
        updated_at
    )
    VALUES (
        v_customer_b,
        v_store_b,
        'Cliente Sintético R14 B',
        'r14-customer-b@example.invalid',
        '+5500000000000',
        '+5500000000000',
        'Curitiba',
        'PR',
        now(),
        now()
    );

    INSERT INTO papelemi_engine.orders (
        id, store_id, order_code, customer_id,
        customer_name, customer_email, customer_phone,
        address_cep, address_street, address_number,
        address_neighborhood, address_city, address_state,
        shipping_method, shipping_price, subtotal, total,
        status, payment_status, created_at, updated_at
    )
    VALUES (
        v_order_b, v_store_b, 'R14-B-TEST-0001', v_customer_b,
        'Cliente Sintético R14 B', 'r14-order-b@example.invalid', '+5500000000000',
        '80000000', 'Rua de Teste', '1',
        'Centro', 'Curitiba', 'PR',
        'Teste', 0, 10, 10,
        'pending', 'pending', now(), now()
    );

    PERFORM set_config(
        'app.r14_test_store_a',
        v_store_a::TEXT,
        TRUE
    );

    PERFORM set_config(
        'app.r14_test_store_b',
        v_store_b::TEXT,
        TRUE
    );

    PERFORM set_config(
        'app.r14_test_admin_a',
        'b14b0000-0000-4000-8000-000000000007',
        TRUE
    );

    PERFORM set_config(
        'app.r14_test_admin_b',
        'b14b0000-0000-4000-8000-000000000002',
        TRUE
    );

    PERFORM set_config(
        'app.r14_test_platform_admin',
        'b14b0000-0000-4000-8000-000000000003',
        TRUE
    );

    PERFORM set_config(
        'app.r14_test_unassociated',
        'b14b0000-0000-4000-8000-000000000004',
        TRUE
    );

    PERFORM set_config(
        'app.r14_test_customer_b',
        v_customer_b::TEXT,
        TRUE
    );

    PERFORM set_config(
        'app.r14_test_order_b',
        v_order_b::TEXT,
        TRUE
    );

    PERFORM set_config(
        'app.r14_test_product_b',
        v_product_ids[1]::TEXT,
        TRUE
    );

    PERFORM set_config(
        'app.r14_test_product_a',
        v_source_product::TEXT,
        TRUE
    );

    PERFORM set_config(
        'app.r14_test_a_slug',
        v_slug_a,
        TRUE
    );

    PERFORM set_config(
        'app.r14_test_category_a',
        v_source_category::TEXT,
        TRUE
    );

END;
$$;

SELECT set_config('app.current_store_id', '', TRUE);

SELECT extensions.plan(19);

SELECT set_config(
    'request.jwt.claim.sub',
    current_setting('app.r14_test_admin_a'),
    TRUE
);

SELECT set_config(
    'request.jwt.claims',
    jsonb_build_object(
        'sub', current_setting('app.r14_test_admin_a'),
        'role', 'authenticated',
        'aud', 'authenticated'
    )::TEXT,
    TRUE
);

SET LOCAL ROLE authenticated;

SELECT extensions.is(
    (
        SELECT count(*)
          FROM papelemi_engine.products
         WHERE store_id =
               current_setting('app.r14_test_store_a')::UUID
    ),
    8::BIGINT,
    'Admin A visualiza os 8 produtos da Loja A'
);

SELECT extensions.is(
    (
        SELECT count(*)
          FROM papelemi_engine.products
         WHERE store_id =
               current_setting('app.r14_test_store_b')::UUID
    ),
    0::BIGINT,
    'Admin A não visualiza produtos da Loja B'
);

WITH changed AS (
    UPDATE papelemi_engine.products SET name = name
    WHERE id = current_setting('app.r14_test_product_b')::UUID
    RETURNING id
)
SELECT extensions.is(
    (SELECT count(*) FROM changed), 0::BIGINT,
    'Admin A não consegue alterar produto da Loja B'
);

SELECT extensions.is(
    (
        SELECT count(*)
          FROM papelemi_engine.orders
         WHERE id =
               current_setting(
                   'app.r14_test_order_b'
               )::UUID
    ),
    0::BIGINT,
    'Admin A não consulta pedido da Loja B'
);

SELECT extensions.is(
    (
        SELECT count(*)
          FROM papelemi_engine.customers
         WHERE id =
               current_setting(
                   'app.r14_test_customer_b'
               )::UUID
    ),
    0::BIGINT,
    'Admin A não acessa cliente da Loja B'
);

SELECT extensions.throws_ok(
    format(
        'UPDATE papelemi_engine.products
            SET store_id = %L::UUID
          WHERE id = %L::UUID',
        current_setting('app.r14_test_store_b'),
        current_setting('app.r14_test_product_a')
    ),
    '42501',
    NULL,
    'Admin A não consegue transferir produto para outra loja'
);

RESET ROLE;

SELECT set_config(
    'request.jwt.claim.sub',
    current_setting('app.r14_test_admin_b'),
    TRUE
);

SELECT set_config(
    'request.jwt.claims',
    jsonb_build_object(
        'sub', current_setting('app.r14_test_admin_b'),
        'role', 'authenticated',
        'aud', 'authenticated'
    )::TEXT,
    TRUE
);

SET LOCAL ROLE authenticated;

SELECT extensions.is(
    (
        SELECT count(*)
          FROM papelemi_engine.products
         WHERE store_id =
               current_setting('app.r14_test_store_b')::UUID
    ),
    3::BIGINT,
    'Admin B visualiza os 3 produtos da Loja B'
);

SELECT extensions.is(
    (
        SELECT count(*)
          FROM papelemi_engine.products
         WHERE store_id =
               current_setting('app.r14_test_store_a')::UUID
    ),
    0::BIGINT,
    'Admin B não visualiza produtos da Loja A'
);

SELECT extensions.is(
    (
        SELECT count(*)
          FROM papelemi_engine.products
         WHERE slug = current_setting('app.r14_test_a_slug')
    ),
    1::BIGINT,
    'Admin B resolve somente seu produto ao reutilizar o slug da Loja A'
);

SELECT extensions.is(
    (
        SELECT id
          FROM papelemi_engine.products
         WHERE slug = current_setting('app.r14_test_a_slug')
    ),
    current_setting('app.r14_test_product_b')::UUID,
    'Slug compartilhado aponta para o UUID do produto da Loja B'
);

SELECT extensions.is(
    (
        SELECT count(*)
          FROM papelemi_engine.products
         WHERE id = current_setting('app.r14_test_product_a')::UUID
    ),
    0::BIGINT,
    'Admin B não consulta o produto A pelo UUID'
);

SELECT extensions.is(
    (
        SELECT count(*)
          FROM papelemi_engine.orders
         WHERE id = current_setting('app.r14_test_order_b')::UUID
    ),
    1::BIGINT,
    'Admin B consulta seu próprio pedido sintético'
);

SELECT extensions.throws_ok(
    format(
        'UPDATE papelemi_engine.products
            SET category_id = %L::UUID
          WHERE id = %L::UUID
            AND store_id = %L::UUID',
        current_setting('app.r14_test_category_a'),
        current_setting('app.r14_test_product_b'),
        current_setting('app.r14_test_store_b')
    ),
    '23503',
    NULL,
    'Produto B não pode referenciar categoria da Loja A'
);

RESET ROLE;

-- A role in one tenant must not grant the same role in another tenant.
SELECT set_config('request.jwt.claim.sub', 'b14b0000-0000-4000-8000-000000000008', TRUE);
SELECT set_config('request.jwt.claims',
    '{"sub":"b14b0000-0000-4000-8000-000000000008","role":"authenticated","is_anonymous":false}', TRUE);
SET LOCAL ROLE authenticated;
WITH changed AS (
    UPDATE papelemi_engine.products SET name=name
    WHERE id=current_setting('app.r14_test_product_b')::UUID
    RETURNING id
)
SELECT extensions.is((SELECT count(*) FROM changed), 0::BIGINT,
    'Admin A + customer B cannot update a product in B');
RESET ROLE;

SELECT set_config(
    'request.jwt.claim.sub',
    current_setting('app.r14_test_unassociated'),
    TRUE
);

SELECT set_config(
    'request.jwt.claims',
    jsonb_build_object(
        'sub', current_setting('app.r14_test_unassociated'),
        'role', 'authenticated',
        'aud', 'authenticated'
    )::TEXT,
    TRUE
);

SET LOCAL ROLE authenticated;

SELECT extensions.throws_ok(
    format(
        'SELECT *
           FROM papelemi_engine.get_store_context(%L::UUID)',
        current_setting('app.r14_test_store_a')
    ),
    '42501',
    NULL,
    'Usuário sem associação não acessa contexto administrativo'
);

RESET ROLE;

SELECT set_config(
    'request.jwt.claim.sub',
    current_setting('app.r14_test_platform_admin'),
    TRUE
);

SELECT set_config(
    'request.jwt.claims',
    jsonb_build_object(
        'sub', current_setting('app.r14_test_platform_admin'),
        'role', 'authenticated',
        'aud', 'authenticated'
    )::TEXT,
    TRUE
);

SET LOCAL ROLE authenticated;

SELECT extensions.ok(
    (
        SELECT count(*) >= 2
          FROM papelemi_engine.get_my_stores()
    ),
    'Platform Admin possui acesso às lojas A e B'
);

SELECT extensions.is(
    (
        SELECT count(*)
          FROM pg_trigger t
          JOIN pg_class rel ON rel.oid = t.tgrelid
          JOIN pg_namespace ns ON ns.oid = rel.relnamespace
         WHERE ns.nspname = 'papelemi_engine'
           AND t.tgname = 'r14_00_store_scope'
           AND NOT t.tgisinternal
    ),
    140::BIGINT,
    'As 140 tabelas tenant possuem trigger de contexto'
);

SELECT extensions.ok(
    (
        SELECT count(*) >= 25
          FROM pg_constraint fk
          JOIN pg_class child ON child.oid = fk.conrelid
          JOIN pg_namespace child_ns ON child_ns.oid = child.relnamespace
          JOIN pg_class parent ON parent.oid = fk.confrelid
          JOIN pg_namespace parent_ns ON parent_ns.oid = parent.relnamespace
          JOIN pg_attribute child_store
            ON child_store.attrelid = child.oid
           AND child_store.attname = 'store_id'
           AND child_store.attnum = ANY(fk.conkey)
          JOIN pg_attribute parent_store
            ON parent_store.attrelid = parent.oid
           AND parent_store.attname = 'store_id'
           AND parent_store.attnum = ANY(fk.confkey)
         WHERE fk.contype = 'f'
           AND child_ns.nspname = 'papelemi_engine'
           AND parent_ns.nspname = 'papelemi_engine'
    ),
    'As FKs entre tabelas tenant carregam store_id'
);

SELECT extensions.is(
    (
        SELECT count(*)
          FROM papelemi_engine.products
         WHERE store_id IN (
             current_setting(
                 'app.r14_test_store_a'
             )::UUID,
             current_setting(
                 'app.r14_test_store_b'
             )::UUID
         )
    ),
    11::BIGINT,
    'Platform Admin consulta os 8 produtos A e 3 produtos B'
);

RESET ROLE;

SELECT * FROM extensions.finish();

ROLLBACK;
