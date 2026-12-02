-- ARQUIVO 1: 20261202120000_add_store_uuid_registry.sql
BEGIN;

DO $$
DECLARE
    v_count INTEGER;
BEGIN
    IF to_regclass('public.stores') IS NULL THEN
        RAISE EXCEPTION 'R14.1: public.stores não existe';
    END IF;

    ALTER TABLE public.stores
        ADD COLUMN IF NOT EXISTS id UUID;

    UPDATE public.stores
       SET id = gen_random_uuid()
     WHERE id IS NULL;

    ALTER TABLE public.stores
        ALTER COLUMN id SET DEFAULT gen_random_uuid();

    ALTER TABLE public.stores
        ALTER COLUMN id SET NOT NULL;

    CREATE UNIQUE INDEX IF NOT EXISTS public_stores_id_uidx
        ON public.stores (id);

    SELECT count(*)
      INTO v_count
      FROM public.stores
     WHERE store_key = 'papelemi';

    IF v_count <> 1 THEN
        RAISE EXCEPTION
            'R14.1: esperado exatamente um registro store_key=papelemi; encontrado %',
            v_count;
    END IF;

    IF EXISTS (
        SELECT 1
          FROM public.stores
         WHERE id IS NULL
    ) THEN
        RAISE EXCEPTION 'R14.1: existem lojas sem UUID';
    END IF;

    COMMENT ON COLUMN public.stores.id IS
        'Identificador UUID canônico da loja para relacionamentos multiloja. store_key permanece como identificador público.';

    COMMENT ON COLUMN public.stores.store_key IS
        'Identificador público e legado da loja. Preservado para compatibilidade.';
END;
$$;

COMMIT;
