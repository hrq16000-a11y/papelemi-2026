import { describe, expect, it } from "vitest";
import {
  findExactMunicipality,
  normalizeIbgeMunicipalities,
  normalizeBrazilianUF,
  parseMunicipalityQuery,
  parseVercelMunicipalityHint,
  suggestMunicipalities,
  type BrazilianMunicipality,
} from "./brazilian-municipalities";

const municipalities: BrazilianMunicipality[] = [
  { id: 4106902, city: "Curitiba", state: "PR" },
  { id: 1721000, city: "Palmas", state: "TO" },
  { id: 3550308, city: "São Paulo", state: "SP" },
];

describe("Brazilian municipality/UF contract", () => {
  it("decodes the Vercel visitor city and validates the Brazilian state code", () => {
    expect(parseVercelMunicipalityHint({
      country: "BR", region: "BR-PR", city: "S%C3%A3o%20Jos%C3%A9%20dos%20Pinhais",
    })).toEqual({ city: "São José dos Pinhais", state: "PR" });
    expect(parseVercelMunicipalityHint({ country: "US", region: "CA", city: "Los Angeles" })).toBeNull();
    expect(parseVercelMunicipalityHint({ country: "BR", region: "XX", city: "Curitiba" })).toBeNull();
  });

  it("rejects incompatible city and UF pairs", () => {
    expect(findExactMunicipality("Curitiba", "PR", municipalities)?.id).toBe(4106902);
    expect(findExactMunicipality("Curitiba", "SP", municipalities)).toBeNull();
    expect(findExactMunicipality("Palmas", "RS", municipalities)).toBeNull();
    expect(findExactMunicipality("Palmas", null, municipalities)?.state).toBe("TO");
  });

  it("returns null for an empty municipality catalog or empty city", () => {
    expect(findExactMunicipality("Curitiba", "PR", [])).toBeNull();
    expect(findExactMunicipality("", "PR", municipalities)).toBeNull();
  });

  it("requires UF when a city name is ambiguous", () => {
    const duplicates = [
      { id: 1, city: "Bom Jesus", state: "PI" },
      { id: 2, city: "Bom Jesus", state: "RS" },
    ];
    expect(findExactMunicipality("Bom Jesus", null, duplicates)).toBeNull();
    expect(findExactMunicipality("Bom Jesus", "PI", duplicates)?.id).toBe(1);
  });

  it("parses and suggests combined city/UF options", () => {
    expect(parseMunicipalityQuery("São Paulo, SP")).toEqual({ city: "São Paulo", state: "SP" });
    expect(suggestMunicipalities("Curitiba/PR", municipalities)).toEqual([municipalities[0]]);
    expect(suggestMunicipalities("Curitiba/SP", municipalities)).toEqual([]);
    expect(suggestMunicipalities("Curitiba - XX", municipalities)).toEqual([]);
  });

  it("normalizes the IBGE municipality hierarchy and UF codes", () => {
    expect(normalizeIbgeMunicipalities([
      { id: 4106902, nome: "Curitiba", microrregiao: { mesorregiao: { UF: { sigla: "PR" } } } },
      { id: "bad", nome: "Cidade", microrregiao: { mesorregiao: { UF: { sigla: "PR" } } } },
    ])).toEqual([municipalities[0]]);
    expect(normalizeBrazilianUF("BR-RS")).toBe("RS");
  });
});
