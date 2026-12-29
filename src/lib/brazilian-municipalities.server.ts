import {
  findExactMunicipality,
  normalizeIbgeMunicipalities,
  parseMunicipalityQuery,
  parseVercelMunicipalityHint,
  suggestMunicipalities,
  type BrazilianMunicipality,
} from "./brazilian-municipalities";

const IBGE_API = "https://servicodados.ibge.gov.br/api/v1/localidades";
const CACHE_TTL_MS = 6 * 60 * 60 * 1000;
const cache = new Map<string, { expiresAt: number; values: BrazilianMunicipality[] }>();

async function loadMunicipalities(state?: string): Promise<BrazilianMunicipality[]> {
  const key = state ?? "BR";
  const existing = cache.get(key);
  if (existing && existing.expiresAt > Date.now()) return existing.values;
  const endpoint = state
    ? `${IBGE_API}/estados/${state}/municipios?orderBy=nome`
    : `${IBGE_API}/municipios?orderBy=nome`;
  const response = await fetch(endpoint, {
    cache: "force-cache",
    headers: { Accept: "application/json" },
    signal: AbortSignal.timeout(5000),
  });
  if (!response.ok) throw new Error("Catálogo de municípios indisponível.");
  const values = normalizeIbgeMunicipalities(await response.json())
    .filter((item) => !state || item.state === state);
  if (!values.length) throw new Error("Catálogo de municípios sem registros válidos.");
  cache.set(key, { expiresAt: Date.now() + CACHE_TTL_MS, values });
  return values;
}

export async function getPapeLemiVisitorMunicipality(headers: {
  country: string | null;
  region: string | null;
  city: string | null;
}) {
  const hint = parseVercelMunicipalityHint(headers);
  if (!hint) return null;
  const values = await loadMunicipalities(hint.state);
  const municipality = findExactMunicipality(hint.city, hint.state, values);
  return municipality ? { ...municipality, source: "ip" as const } : null;
}

export async function searchPapeLemiMunicipalities(query: string) {
  const parsed = parseMunicipalityQuery(query);
  const values = await loadMunicipalities(parsed.state ?? undefined);
  return suggestMunicipalities(query, values);
}

export async function resolvePapeLemiMunicipality(city: string, state: string) {
  const uf = state.trim().toUpperCase();
  const values = await loadMunicipalities(uf);
  return findExactMunicipality(city, uf, values);
}
