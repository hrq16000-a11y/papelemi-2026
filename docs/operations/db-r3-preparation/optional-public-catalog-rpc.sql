-- OPTIONAL, NOT in the R3 apply manifest. Separate review if direct anonymous REST
-- catalog access is later required. The current storefront uses engineAdmin() server-side.
CREATE SCHEMA papelemi_api;
REVOKE ALL ON SCHEMA papelemi_api FROM PUBLIC, anon, authenticated;
GRANT USAGE ON SCHEMA papelemi_api TO anon, authenticated;

CREATE FUNCTION papelemi_api.catalog_public(_limit integer DEFAULT 50)
RETURNS TABLE (slug text, name text, category_slug text, price numeric)
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
  SELECT p.slug, p.name, c.slug, p.price
  FROM papelemi_engine.products p
  JOIN papelemi_engine.categories c ON c.id=p.category_id
  WHERE p.is_active IS TRUE AND c.is_draft IS FALSE AND c.is_indexed IS TRUE
  ORDER BY p.slug
  LIMIT least(100, greatest(1, coalesce(_limit,50)))
$function$;
ALTER FUNCTION papelemi_api.catalog_public(integer) OWNER TO postgres;
REVOKE ALL ON FUNCTION papelemi_api.catalog_public(integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION papelemi_api.catalog_public(integer) TO anon, authenticated;
-- Add papelemi_api to the Data API allowlist only after independent review.
-- No engine schema USAGE or raw-table SELECT for anon; no dynamic SQL or PII.
