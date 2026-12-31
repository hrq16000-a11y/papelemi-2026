import {
  normalizeBrazilianUF,
  normalizeMunicipalityText,
  type BrazilianMunicipality,
} from "./brazilian-municipalities";

type DeliveryAddress = {
  cep: string;
  city: string;
  state: string;
  municipalityIbgeId: number;
};

/**
 * Check the quoted CEP and UF against the explicitly selected delivery
 * municipality before any order quote, gateway call or order write.
 * This is not a postal-address lookup: IBGE verifies the municipality/UF,
 * not the street or the actual postal code assignment.
 */
export async function validateCheckoutDeliveryAddress<T extends DeliveryAddress>(
  address: T,
  destinationZip: string,
  destinationState: string,
  resolveMunicipality: (city: string, state: string) => Promise<BrazilianMunicipality | null>,
): Promise<T> {
  const cep = address.cep.replace(/\D/g, "");
  if (!/^\d{8}$/.test(cep) || cep !== destinationZip.replace(/\D/g, "")) {
    throw new Error("O CEP utilizado na cotação precisa ser o mesmo do endereço de entrega.");
  }

  const state = normalizeBrazilianUF(address.state);
  if (!state || normalizeBrazilianUF(destinationState) !== state) {
    throw new Error("A UF utilizada na cotação precisa ser a mesma do endereço de entrega. Corrija a cidade e UF.");
  }
  if (!Number.isSafeInteger(address.municipalityIbgeId) || address.municipalityIbgeId <= 0) {
    throw new Error("Selecione uma cidade e UF compatíveis na lista oficial.");
  }

  let municipality: BrazilianMunicipality | null;
  try {
    municipality = await resolveMunicipality(address.city, state);
  } catch {
    throw new Error("Não foi possível validar a cidade e a UF agora. Tente novamente.");
  }
  if (
    !municipality ||
    municipality.id !== address.municipalityIbgeId ||
    municipality.state !== state ||
    normalizeMunicipalityText(municipality.city) !== normalizeMunicipalityText(address.city)
  ) {
    throw new Error("A cidade e a UF não correspondem a um município oficial. Corrija o endereço de entrega.");
  }
  return { ...address, cep, city: municipality.city, state, municipalityIbgeId: municipality.id };
}
