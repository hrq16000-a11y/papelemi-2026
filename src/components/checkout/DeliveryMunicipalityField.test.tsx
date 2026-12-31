// @vitest-environment jsdom
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { DeliveryMunicipalityField } from "./DeliveryMunicipalityField";

const { visitor, search } = vi.hoisted(() => ({
  visitor: vi.fn(),
  search: vi.fn(),
}));

vi.mock("@tanstack/react-start", () => ({
  useServerFn: (fn: unknown) => fn,
}));

vi.mock("@/lib/brazilian-municipalities.functions", () => ({
  getPapeLemiVisitorLocation: visitor,
  searchPapeLemiMunicipalityOptions: search,
}));

const curitiba = { id: 4106902, city: "Curitiba", state: "PR" };
const saoPaulo = { id: 3550308, city: "São Paulo", state: "SP" };
const saoPauloDeOlivenca = { id: 1303908, city: "São Paulo de Olivença", state: "AM" };
const bomJesusPi = { id: 2201903, city: "Bom Jesus", state: "PI" };
const bomJesusRs = { id: 4302303, city: "Bom Jesus", state: "RS" };

function renderField(onChange = vi.fn()) {
  render(
    <DeliveryMunicipalityField
      city=""
      state=""
      municipalityIbgeId={null}
      onChange={onChange}
    />,
  );
  return { input: screen.getByRole("combobox"), onChange };
}

beforeEach(() => {
  visitor.mockResolvedValue(null);
  search.mockReset();
});

afterEach(() => {
  cleanup();
  vi.clearAllMocks();
});

describe("DeliveryMunicipalityField", () => {
  it("does not select a shorter exact city while the visitor is still typing a longer municipality", async () => {
    search.mockResolvedValue([saoPaulo, saoPauloDeOlivenca]);
    const { input, onChange } = renderField();

    fireEvent.change(input, { target: { value: "São Paulo" } });
    await screen.findByRole("option", { name: "São Paulo/SP" });

    expect((input as HTMLInputElement).value).toBe("São Paulo");
    expect(onChange).toHaveBeenLastCalledWith(null);
  });

  it("selects a unique explicit city/UF pair", async () => {
    search.mockResolvedValue([curitiba]);
    const { input, onChange } = renderField();

    fireEvent.change(input, { target: { value: "Curitiba/PR" } });
    await waitFor(() => expect(onChange).toHaveBeenLastCalledWith(curitiba));
  });

  it("supports ArrowDown and Enter for an ambiguous municipality", async () => {
    search.mockResolvedValue([bomJesusPi, bomJesusRs]);
    const { input, onChange } = renderField();

    fireEvent.change(input, { target: { value: "Bom Jesus" } });
    await screen.findByRole("option", { name: "Bom Jesus/PI" });
    fireEvent.keyDown(input, { key: "ArrowDown" });

    const activeId = (input as HTMLInputElement).getAttribute("aria-activedescendant");
    expect(activeId).toBe("delivery-city-uf-option-2201903");

    fireEvent.keyDown(input, { key: "Enter" });
    await waitFor(() => expect(onChange).toHaveBeenLastCalledWith(bomJesusPi));
  });

  it("closes the suggestion list with Escape", async () => {
    search.mockResolvedValue([bomJesusPi, bomJesusRs]);
    const { input } = renderField();

    fireEvent.change(input, { target: { value: "Bom Jesus" } });
    await screen.findByRole("option", { name: "Bom Jesus/PI" });
    fireEvent.keyDown(input, { key: "Escape" });

    expect(screen.queryByRole("listbox")).toBeNull();
  });

  it("removes the active option when a new search returns no municipalities", async () => {
    search.mockResolvedValueOnce([bomJesusPi, bomJesusRs]).mockResolvedValue([]);
    const { input, onChange } = renderField();

    fireEvent.change(input, { target: { value: "Bom Jesus" } });
    await screen.findByRole("option", { name: "Bom Jesus/PI" });
    fireEvent.keyDown(input, { key: "ArrowDown" });
    expect(input.getAttribute("aria-activedescendant")).toBe("delivery-city-uf-option-2201903");

    fireEvent.change(input, { target: { value: "Cidade inexistente" } });
    await waitFor(() => expect(search).toHaveBeenLastCalledWith({ data: { query: "Cidade inexistente" } }));
    expect(screen.queryByRole("listbox")).toBeNull();
    expect(input.getAttribute("aria-activedescendant")).toBeNull();
    fireEvent.keyDown(input, { key: "Enter" });
    expect(onChange).toHaveBeenLastCalledWith(null);
  });

  it("shows a catalog-unavailable message when the server lookup fails", async () => {
    search.mockRejectedValue(new Error("IBGE unavailable"));
    const { input } = renderField();

    fireEvent.change(input, { target: { value: "Curitiba/PR" } });
    expect(await screen.findByText("Catálogo temporariamente indisponível. Tente novamente.")).toBeTruthy();
  });
});
