export const BRAZILIAN_UFS = new Set([
  "AC", "AL", "AP", "AM", "BA", "CE", "DF", "ES", "GO",
  "MA", "MT", "MS", "MG", "PA", "PB", "PR", "PE", "PI",
  "RJ", "RN", "RS", "RO", "RR", "SC", "SP", "SE", "TO",
]);

export type BrazilianMunicipality = {
  id: number;
  city: string;
  state: string;
};

export function normalizeMunicipalityText(value: string) {
  return value.normalize("NFD").replace(/[\u0300-\u036f]/g, "").toLowerCase().replace(/\s+/g, " ").trim();
}

export function normalizeBrazilianUF(value: string | null | undefined): string | null {
  const raw = value?.trim().toUpperCase() ?? "";
  const state = raw.startsWith("BR-") ? raw.slice(3) : raw;
  return BRAZILIAN_UFS.has(state) ? state : null;
}

export function parseMunicipalityQuery(value: string): { city: string; state: string | null } {
  const query = value.trim();
  const match = /^(.*?)(?:\s*\/\s*|\s*,\s*|\s+-\s+)([a-z]{2})$/i.exec(query);
  return {
    city: (match?.[1] ?? query).trim(),
    state: match ? normalizeBrazilianUF(match[2]) : null,
  };
}

export function parseVercelMunicipalityHint(headers: {
  country: string | null;
  region: string | null;
  city: string | null;
}): { city: string; state: string } | null {
  if (headers.country?.trim().toUpperCase() !== "BR" || !headers.city) return null;
  const state = normalizeBrazilianUF(headers.region);
  if (!state) return null;
  let city = headers.city;
  try { city = decodeURIComponent(city); } catch { return null; }
  city = city.trim().replace(/\s+/g, " ");
  if (!/^[\p{L}\p{M}0-9 .'-]{2,100}$/u.test(city)) return null;
  return { city, state };
}

type IbgeMunicipalityRecord = {
  id?: unknown;
  nome?: unknown;
  microrregiao?: { mesorregiao?: { UF?: { sigla?: unknown } | null } | null } | null;
  "regiao-imediata"?: { "regiao-intermediaria"?: { UF?: { sigla?: unknown } | null } | null } | null;
  UF?: { sigla?: unknown } | null;
};

export function normalizeIbgeMunicipalities(value: unknown): BrazilianMunicipality[] {
  if (!Array.isArray(value)) return [];
  const result: BrazilianMunicipality[] = [];
  for (const raw of value) {
    if (!raw || typeof raw !== "object") continue;
    const item = raw as IbgeMunicipalityRecord;
    const id = Number(item.id);
    const city = typeof item.nome === "string" ? item.nome.trim() : "";
    const rawState =
      item.microrregiao?.mesorregiao?.UF?.sigla ??
      item["regiao-imediata"]?.["regiao-intermediaria"]?.UF?.sigla ??
      item.UF?.sigla;
    const state = normalizeBrazilianUF(typeof rawState === "string" ? rawState : null);
    if (!Number.isSafeInteger(id) || id <= 0 || !state ||
      !/^[\p{L}\p{M}0-9 .'-]{2,100}$/u.test(city)) continue;
    result.push({ id, city, state });
  }
  return result;
}

export function findExactMunicipality(
  city: string,
  state: string | null,
  municipalities: BrazilianMunicipality[],
): BrazilianMunicipality | null {
  const name = normalizeMunicipalityText(city);
  const uf = state ? normalizeBrazilianUF(state) : null;
  if (!name || (state && !uf)) return null;
  const matches = municipalities.filter((item) =>
    normalizeMunicipalityText(item.city) === name && (!uf || item.state === uf),
  );
  return matches.length === 1 ? (matches[0] ?? null) : null;
}

export function suggestMunicipalities(
  query: string,
  municipalities: BrazilianMunicipality[],
  limit = 8,
): BrazilianMunicipality[] {
  const parsed = parseMunicipalityQuery(query);
  const term = normalizeMunicipalityText(parsed.city);
  const suffix = /^(.*?)(?:\s*\/\s*|\s*,\s*|\s+-\s+)([a-z]{2})$/i.exec(query.trim());
  if (term.length < 2 || (suffix && !normalizeBrazilianUF(suffix[2]))) return [];
  return municipalities
    .filter((item) => (!parsed.state || item.state === parsed.state) &&
      normalizeMunicipalityText(item.city).includes(term))
    .sort((a, b) => {
      const aStarts = normalizeMunicipalityText(a.city).startsWith(term) ? 0 : 1;
      const bStarts = normalizeMunicipalityText(b.city).startsWith(term) ? 0 : 1;
      return aStarts - bStarts || a.city.localeCompare(b.city, "pt-BR") || a.state.localeCompare(b.state);
    })
    .slice(0, Math.max(1, Math.min(limit, 12)));
}
