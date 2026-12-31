import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

// Call the real server-function handlers and their real Zod validators in-process.
// All DB/network/payment boundaries below are isolated synthetic doubles.
const fixture = vi.hoisted(() => ({
  price: 30,
  shipping: true,
  from: vi.fn(),
  rpc: vi.fn(),
  gateway: vi.fn(),
  publicClient: vi.fn(() => { throw new Error("Unexpected public DB access"); }),
}));

vi.mock("@tanstack/react-start", () => ({
  createServerFn: () => {
    let validator: { parse(data: unknown): unknown } | undefined;
    const chain = {
      validator: (value: { parse(data: unknown): unknown }) => { validator = value; return chain; },
      middleware: () => chain,
      handler: (fn: (input: { data: unknown }) => unknown) => async (input: { data: unknown }) =>
        fn({ data: validator ? validator.parse(input.data) : input.data }),
    };
    return chain;
  },
}));
vi.mock("@supabase/supabase-js", () => ({ createClient: fixture.publicClient }));
vi.mock("@/integrations/supabase/auth-middleware", () => ({ requireSupabaseAuth: {} }));
vi.mock("@/lib/engine.server", () => ({ engineAdmin: () => ({ from: fixture.from, rpc: fixture.rpc }) }));
vi.mock("@/lib/mp", () => ({ mpConfigured: () => false, mpRequest: fixture.gateway, confirmOrderByReference: fixture.gateway }));
vi.mock("@/lib/brazilian-municipalities.server", () => ({
  resolvePapeLemiMunicipality: async () => ({ id: 4106902, city: "Curitiba", state: "PR" }),
}));
vi.mock("@/lib/catalog.repository.server", () => ({
  productFromEngineRow: (row: { price: number }, category: string) => ({
    slug: "qa-product", name: "Produto sintético", category, description: "Fixture",
    images: [], price: row.price, colors: [], sizes: [], finishes: [],
    productionDays: "10 dias", published: true, personalizable: false, personalization: [],
  }),
}));
vi.mock("@/lib/shipping-quote.server", () => ({
  buildShippingQuote: async (input: { destinationZip?: string; destinationState?: string; selectedOptionId?: string }) => {
    const option = { id: "qa-frete", provider: "QA", service_name: "Entrega QA", price: 0, estimated_delivery_days: "2 dias", estimated: true, requiresConfirmation: true };
    const selected = fixture.shipping && input.selectedOptionId === option.id;
    return {
      shipping: 0, options: fixture.shipping ? [option] : [],
      selectedOption: selected ? option : null,
      selectedOptionId: selected ? option.id : null,
      selectionChanged: Boolean(input.selectedOptionId && !selected),
      destinationZip: input.destinationZip, destinationState: input.destinationState,
    };
  },
}));

import { createOrder, getOrderQuote } from "@/lib/shop.functions";

const quoteData = {
  items: [{ slug: "qa-product", qty: 2, options: {} }],
  destinationZip: "80000000", destinationState: "PR", shippingOptionId: "qa-frete",
};

const orderData = (quoteToken: string) => ({
  ...quoteData,
  quoteToken,
  requestId: "12345678-1234-4234-8234-123456789abc",
  customer: { name: "Fixture QA", email: "qa@example.invalid", phone: "41000000000" },
  address: {
    cep: "80000000", street: "Rua QA", number: "1", complement: "", district: "Bairro QA",
    city: "Curitiba", state: "PR", municipalityIbgeId: 4106902,
  },
  customerNotes: "",
  acceptedPrivacy: true as const,
});

function query(data: unknown) {
  const result = Promise.resolve({ data, error: null });
  const chain = { select: vi.fn(), in: vi.fn(), eq: vi.fn(), then: result.then.bind(result) };
  chain.select.mockReturnValue(chain);
  chain.in.mockReturnValue(chain);
  chain.eq.mockReturnValue(chain);
  return chain;
}

beforeEach(() => {
  fixture.price = 30; fixture.shipping = true;
  fixture.from.mockReset().mockImplementation((name: string) => {
    if (name === "products") return query([{ slug: "qa-product", category_id: "qa-category-id", price: fixture.price, images: [] }]);
    if (name === "categories") return query([{ id: "qa-category-id", slug: "qa" }]);
    throw new Error("Unexpected table in checkout fixture");
  });
  fixture.rpc.mockReset().mockRejectedValue(new Error("Unexpected RPC"));
  fixture.gateway.mockReset().mockRejectedValue(new Error("Unexpected payment"));
  fixture.publicClient.mockClear();
  vi.stubGlobal("fetch", vi.fn(() => { throw new Error("Network forbidden in checkout fixture"); }));
});
afterEach(() => { vi.unstubAllGlobals(); });

describe("F3.1 real handler errors carry a stable checkout contract", () => {
  it("declines an old quote fingerprint before any create-order RPC; recalculation yields R$70", async () => {
    const before = await getOrderQuote({ data: quoteData });
    expect(before.total).toBe(60);
    fixture.price = 35;
    await expect(createOrder({ data: orderData(before.quoteToken) })).rejects.toThrow(/^PRICE_CHANGED$/);
    expect(fixture.rpc).not.toHaveBeenCalled();
    const after = await getOrderQuote({ data: quoteData });
    expect(after.total).toBe(70);
    expect(after.quoteToken).not.toBe(before.quoteToken);
    expect(fixture.publicClient).not.toHaveBeenCalled();
    expect(fixture.gateway).not.toHaveBeenCalled();
  });

  it("preserves the database price-rejection marker after the preflight quote", async () => {
    const before = await getOrderQuote({ data: quoteData });
    fixture.rpc.mockImplementationOnce(async () => {
      fixture.price = 35;
      return { data: null, error: { message: "PRICE_CHANGED", code: "P0001" } };
    });
    await expect(createOrder({ data: orderData(before.quoteToken) })).rejects.toThrow(/^PRICE_CHANGED$/);
    expect(fixture.rpc).toHaveBeenCalledTimes(1);
    expect(fixture.rpc.mock.calls[0]?.[0]).toBe("create_order_with_items");
    const after = await getOrderQuote({ data: quoteData });
    expect(after.total).toBe(70);
    expect(fixture.gateway).not.toHaveBeenCalled();
  });

  it("returns SHIPPING_CHANGED for a removed delivery option without writing an order", async () => {
    const before = await getOrderQuote({ data: quoteData });
    fixture.shipping = false;
    await expect(createOrder({ data: orderData(before.quoteToken) })).rejects.toThrow(/^SHIPPING_CHANGED$/);
    expect(fixture.rpc).not.toHaveBeenCalled();
  });

  it("returns ORDER_REQUEST_CONFLICT without invoking payment", async () => {
    const before = await getOrderQuote({ data: quoteData });
    fixture.rpc.mockResolvedValueOnce({ data: null, error: { message: "ORDER_REQUEST_CONFLICT", code: "P0001" } });
    await expect(createOrder({ data: orderData(before.quoteToken) })).rejects.toThrow(/^ORDER_REQUEST_CONFLICT$/);
    expect(fixture.rpc).toHaveBeenCalledTimes(1);
    expect(fixture.gateway).not.toHaveBeenCalled();
  });
});
