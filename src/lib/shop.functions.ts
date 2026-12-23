import { createServerFn } from "@tanstack/react-start";
import { z } from "zod";
import { requireSupabaseAuth } from "@/integrations/supabase/auth-middleware";
import { confirmOrderByReference, mpConfigured, mpRequest } from "@/lib/mp";
import { createClient, type SupabaseClient } from "@supabase/supabase-js";
import type { Database, Json } from "@/integrations/supabase/types";
import type { OrderLifecycleDatabase } from "@/lib/order-lifecycle.types";
import type { CatalogLifecycleDatabase } from "@/lib/catalog-lifecycle.types";
import { categoryAdminSchema, productAdminSchema } from "@/lib/catalog-validation";
import { calculateOrderTotals, prepareOrderItems, roundMoney, type OrderLineInput } from "@/lib/order-integrity";
import { engineAdmin } from "@/lib/engine.server";
import { resolvePapeLemiMunicipality } from "@/lib/brazilian-municipalities.server";
import { validateCheckoutDeliveryAddress } from "@/lib/checkout-delivery-address";
import type { PapeLemiEngineProductRow } from "@/lib/catalog.repository.server";

const PUBLISHED_ORIGIN = "https://www.papelemi.com.br";

// Cliente público (somente leitura) para dados abertos da loja.
function publicClient() {
  const url = process.env["SUPABASE_URL"];
  const key = process.env["SUPABASE_PUBLISHABLE_KEY"];
  if (!url || !key) throw new Error("Banco de dados não configurado");
  return createClient<Database>(url, key, {
    auth: { storage: undefined, persistSession: false, autoRefreshToken: false },
    global: {
      fetch: (input, init) => {
        const headers = new Headers(init?.headers);
        if (headers.get("Authorization") === `Bearer ${key}`) headers.delete("Authorization");
        headers.set("apikey", key);
        return fetch(input, { ...init, headers });
      },
    },
  });
}

export const getCatalog = createServerFn({ method: "GET" }).handler(async () => {
  const { getCatalogFromDatabase } = await import("@/lib/catalog.repository.server");
  return getCatalogFromDatabase();
});

export const getCatalogProduct = createServerFn({ method: "GET" })
  .validator(z.object({ slug: z.string().trim().min(1).max(80) }))
  .handler(async ({ data }) => {
    const { getPublishedProductWithFallback } = await import("@/lib/catalog.repository.server");
    return getPublishedProductWithFallback(data.slug);
  });

export const getCatalogCategory = createServerFn({ method: "GET" })
  .validator(z.object({ slug: z.string().trim().min(1).max(80) }))
  .handler(async ({ data }) => {
    const { getPublishedCategoryWithFallback } = await import("@/lib/catalog.repository.server");
    return getPublishedCategoryWithFallback(data.slug);
  });

export const getCatalogCategoryWithProducts = createServerFn({ method: "GET" })
  .validator(z.object({ slug: z.string().trim().min(1).max(80).regex(/^[a-z0-9-]+$/) }))
  .handler(async ({ data }) => {
    const engine = engineAdmin();
    const { data: category, error: categoryError } = await engine
      .from("categories")
      .select("*")
      .eq("slug", data.slug)
      .eq("is_draft", false)
      .eq("is_indexed", true)
      .maybeSingle();
    if (categoryError) throw new Error("Catálogo temporariamente indisponível.");
    if (!category) return null;

    const { data: rows, error: productsError } = await engine
      .from("products")
      .select("*")
      .eq("category_id", category.id)
      .eq("is_active", true)
      .order("name");
    if (productsError) throw new Error("Catálogo temporariamente indisponível.");

    const { categoryFromEngineRow, productFromEngineRow } = await import("@/lib/catalog.repository.server");
    return {
      category: categoryFromEngineRow(category),
      products: (rows ?? []).map((row) =>
        productFromEngineRow(row as unknown as PapeLemiEngineProductRow, category.slug)
      ),
    };
  });

export const getCatalogCategorySummary = createServerFn({ method: "GET" })
  .validator(z.object({ slug: z.string().trim().min(1).max(80).regex(/^[a-z0-9-]+$/) }))
  .handler(async ({ data }) => {
    const { getPublishedCategoryWithFallback } = await import("@/lib/catalog.repository.server");
    const category = await getPublishedCategoryWithFallback(data.slug);
    return category ? { slug: category.slug, name: category.name } : null;
  });

export const getCuratedPhrases = createServerFn({ method: "GET" }).handler(async () => {
  const sb = publicClient();
  const { data, error } = await sb.from("curated_phrases").select("id,phrase,occasion").eq("store_key", "papelemi").eq("active", true).order("created_at", { ascending: false }).limit(12);
  if (error) throw new Error(error.message);
  return data ?? [];
});

export const validateCoupon = createServerFn({ method: "GET" })
  .validator(z.object({ code: z.string().trim().min(2).max(40) }))
  .handler(async ({ data }) => {
    const engine = engineAdmin();
    const { data: row, error } = await engine
      .from("coupons")
      .select("code,discount_type,discount_value,is_active,valid_from,valid_until,max_uses,used_count")
      .eq("code", data.code.toUpperCase())
      .maybeSingle();
    if (error) throw new Error("Não foi possível consultar o cupom.");
    if (!row?.is_active) return null;
    if (row.valid_from && new Date(row.valid_from).getTime() > Date.now()) return null;
    if (row.valid_until && new Date(row.valid_until).getTime() < Date.now()) return null;
    if (row.max_uses != null && row.used_count >= row.max_uses) return null;
    return {
      code: row.code,
      discountType: row.discount_type === "fixed" ? "fixed" as const : "percent" as const,
      discountValue: Number(row.discount_value),
    };
  });

const orderLineInput = z.object({
  slug: z.string().trim().min(1).max(80),
  qty: z.number().int().min(1).max(999),
  options: z.record(z.string().max(60), z.string().max(500))
    .refine((options) => Object.keys(options).length <= 23, "Número de opções inválido.")
    .refine((options) => Object.entries(options).reduce((total, [key, value]) => total + key.length + value.length + 3, 0) <= 1000, "A personalização excede o limite de 1.000 caracteres."),
});

const quoteInput = z.object({
  items: z.array(orderLineInput).min(1).max(50),
  couponCode: z.string().trim().toUpperCase().min(2).max(40).optional(),
  destinationZip: z.string().trim().regex(/^\d{5}-?\d{3}$/).optional(),
  destinationState: z.string().trim().regex(/^[A-Za-z]{2}$/).optional(),
  shippingOptionId: z.string().trim().min(8).max(64).optional(),
});

const orderInput = quoteInput.extend({
  requestId: z.string().uuid(),
  customer: z.object({
    name: z.string().trim().min(2).max(80),
    email: z.string().trim().email().max(120).toLowerCase(),
    phone: z.string().trim().min(10).max(20).refine((value) => {
      const digits = value.replace(/\D/g, "");
      return digits.length === 10 || digits.length === 11;
    }, "Telefone inválido. Informe DDD e número."),
  }),
  address: z.object({
    cep: z.string().trim().regex(/^\d{5}-?\d{3}$/, "CEP inválido"),
    street: z.string().trim().min(2).max(120),
    number: z.string().trim().min(1).max(20),
    complement: z.string().trim().max(80).default(""),
    district: z.string().trim().min(2).max(80),
    city: z.string().trim().min(2).max(80),
    state: z.string().trim().toUpperCase().regex(/^[A-Z]{2}$/, "UF inválida"),
    municipalityIbgeId: z.number().int().positive(),
  }),
  origin: z.string().url().max(200).optional(),
  customerNotes: z.string().trim().max(1000).default(""),
  acceptedPrivacy: z.literal(true),
  quoteToken: z.string().regex(/^[a-f0-9]{64}$/),
  destinationZip: z.string().trim().regex(/^\d{5}-?\d{3}$/),
  destinationState: z.string().trim().toUpperCase().regex(/^[A-Z]{2}$/, "UF inválida"),
  shippingOptionId: z.string().trim().min(8).max(64),
}).refine((input) => input.destinationZip.replace(/\D/g, "") === input.address.cep.replace(/\D/g, ""), {
  path: ["destinationZip"],
  message: "O CEP utilizado na cotação precisa ser o mesmo do endereço de entrega.",
});

type QuoteInput = z.infer<typeof quoteInput>;

async function buildOrderQuote(input: QuoteInput) {
  const { productFromEngineRow } = await import("@/lib/catalog.repository.server");
  const engine = engineAdmin();
  const slugs = [...new Set(input.items.map((item) => item.slug))];
  const { data: rows, error } = await engine
    .from("products")
    .select("*")
    .in("slug", slugs)
    .eq("is_active", true);

  if (error) throw new Error("Não foi possível consultar os produtos. Tente novamente.");
  const availableRows = rows ?? [];
  const categoryIds = [...new Set(availableRows.flatMap((row) => row.category_id ? [row.category_id] : []))];
  const { data: activeCategories, error: categoryError } = categoryIds.length
    ? await engine.from("categories").select("id,slug").in("id", categoryIds).eq("is_draft", false).eq("is_indexed", true)
    : { data: [], error: null };
  if (categoryError) throw new Error("Não foi possível validar as categorias dos produtos.");
  const categorySlugById = new Map((activeCategories ?? []).map((category) => [category.id, category.slug]));
  const eligibleRows = availableRows.filter((row) => row.category_id && categorySlugById.has(row.category_id));
  if (eligibleRows.length !== slugs.length) throw new Error("Um ou mais produtos não estão mais disponíveis para encomenda.");

  const products = eligibleRows.map((row) => productFromEngineRow(row as unknown as PapeLemiEngineProductRow, categorySlugById.get(row.category_id!)!));
  const items = prepareOrderItems(products, input.items as OrderLineInput[]);
  const baseTotals = calculateOrderTotals(items, null);

  let couponCode: string | null = null;
  let discount = 0;
  if (input.couponCode) {
    const { data: validation, error: couponError } = await engine.rpc("validate_coupon", {
      _code: input.couponCode,
      _subtotal: baseTotals.subtotal,
    });
    if (couponError) throw new Error("Não foi possível revalidar o cupom. Tente novamente.");
    const validationData = validation && typeof validation === "object" && !Array.isArray(validation)
      ? validation as Record<string, Json>
      : {};
    if (validationData["valid"] !== true) {
      const reason = validationData["error"];
      throw new Error(typeof reason === "string" ? reason : "Cupom inválido ou inativo.");
    }
    couponCode = typeof validationData["code"] === "string" ? validationData["code"] : input.couponCode;
    discount = Math.min(baseTotals.subtotal, Math.max(0, roundMoney(Number(validationData["discount_applied"] ?? 0))));
  }

  const { buildShippingQuote } = await import("@/lib/shipping-quote.server");
  const shippingQuote = await buildShippingQuote({
    admin: engine,
    ...(input.destinationZip ? { destinationZip: input.destinationZip } : {}),
    ...(input.destinationState ? { destinationState: input.destinationState } : {}),
    items: input.items,
    products: eligibleRows,
    subtotal: baseTotals.subtotal,
    ...(input.shippingOptionId ? { selectedOptionId: input.shippingOptionId } : {}),
  });
  const productImages = Object.fromEntries(eligibleRows.map((row) => [
    row.slug,
    Array.isArray(row.images) && typeof row.images[0] === "string" ? row.images[0] : null,
  ])) as Record<string, string | null>;
  return {
    items,
    productImages,
    couponCode,
    subtotal: baseTotals.subtotal,
    discount,
    shipping: shippingQuote.shipping,
    total: roundMoney(baseTotals.subtotal - discount + shippingQuote.shipping),
    shippingOptions: shippingQuote.options,
    selectedShippingOption: shippingQuote.selectedOption,
    selectedShippingOptionId: shippingQuote.selectedOptionId,
    shippingSelectionChanged: shippingQuote.selectionChanged,
    destinationZip: shippingQuote.destinationZip,
    destinationState: shippingQuote.destinationState,
  };
}

// Deterministic quote fingerprint, not a keyed signature. The server rebuilds the quote before accepting it.
async function createQuoteToken(quote: Awaited<ReturnType<typeof buildOrderQuote>>) {
  const { createHash } = await import("node:crypto");
  const payload = JSON.stringify({
    items: quote.items,
    couponCode: quote.couponCode,
    destinationZip: quote.destinationZip,
    destinationState: quote.destinationState,
    selectedShippingOption: quote.selectedShippingOption,
    subtotal: quote.subtotal,
    discount: quote.discount,
    shipping: quote.shipping,
    total: quote.total,
  });
  return createHash("sha256").update(payload).digest("hex");
}

export const getOrderQuote = createServerFn({ method: "POST" })
  .validator(quoteInput)
  .handler(async ({ data }) => {
    const quote = await buildOrderQuote(data);
    const quoteToken = await createQuoteToken(quote);
    return {
      items: quote.items.map((item) => ({
        ...item,
        line_total: roundMoney(item.unit_price * item.qty),
      })),
      couponCode: quote.couponCode,
      quoteToken,
      subtotal: quote.subtotal,
      discount: quote.discount,
      shipping: quote.shipping,
      total: quote.total,
      shippingOptions: quote.shippingOptions,
      selectedShippingOption: quote.selectedShippingOption,
      selectedShippingOptionId: quote.selectedShippingOptionId,
      shippingSelectionChanged: quote.shippingSelectionChanged,
    };
  });

function safeOrigin(origin?: string) {
  try {
    const parsed = new URL(origin ?? "");
    if (parsed.protocol === "https:" && ["papelemi.com.br", "www.papelemi.com.br"].includes(parsed.hostname)) return parsed.origin;
  } catch { /* ignora */ }
  return PUBLISHED_ORIGIN;
}

export const createOrder = createServerFn({ method: "POST" })
  .validator(orderInput)
  .handler(async ({ data: input }) => {
    const normalizedAddress = await validateCheckoutDeliveryAddress(
      input.address,
      input.destinationZip,
      input.destinationState,
      resolvePapeLemiMunicipality,
    );
    const quote = await buildOrderQuote({
      ...input,
      destinationZip: normalizedAddress.cep,
      destinationState: normalizedAddress.state,
    });
    if (!quote.selectedShippingOption) {
      throw new Error("Selecione uma opção de entrega antes de continuar.");
    }
    if (quote.shippingSelectionChanged || quote.selectedShippingOption.id !== input.shippingOptionId) {
      throw new Error("A opção de entrega mudou. Atualize a cotação antes de confirmar.");
    }
    const quoteToken = await createQuoteToken(quote);
    if (quoteToken !== input.quoteToken) {
      throw new Error("O orçamento expirou. Atualize o carrinho e tente novamente.");
    }

    const { createHash } = await import("node:crypto");
    const requestHash = createHash("sha256").update(JSON.stringify({
      requestId: input.requestId,
      customer: {
        name: input.customer.name,
        email: input.customer.email.toLowerCase(),
        phone: input.customer.phone,
      },
      address: normalizedAddress,
      items: quote.items.map((item) => ({
        slug: item.slug,
        qty: item.qty,
        unit_price: item.unit_price,
        options: item.options,
      })),
      couponCode: quote.couponCode,
      subtotal: quote.subtotal,
      discount: quote.discount,
      shipping: quote.shipping,
      total: quote.total,
      selectedShippingOption: quote.selectedShippingOption,
      customerNotes: input.customerNotes,
      acceptedPrivacy: input.acceptedPrivacy,
      quoteToken,
    })).digest("hex");

    const orderCode = "PL-" + input.requestId.replace(/-/g, "").slice(0, 24).toUpperCase();
    const paymentReady = mpConfigured() && !quote.selectedShippingOption.requiresConfirmation;
    const privacyConsentAt = new Date().toISOString();
    const shippingSnapshot = {
      option: quote.selectedShippingOption,
      destinationZip: quote.destinationZip,
      destinationState: quote.destinationState,
      quotedShipping: quote.shipping,
      quoteToken,
    };

    const itemsPayload = quote.items.map((item) => {
      const personalization = Object.entries(item.options)
        .filter(([, value]) => value.trim().length > 0)
        .map(([key, value]) => key + ": " + value.trim())
        .join("\n");
      if (personalization.length > 1000) {
        throw new Error("A personalização de um produto excede o limite permitido.");
      }
      return {
        product_slug: item.slug,
        quantity: item.qty,
        unit_price: item.unit_price,
        product_image: quote.productImages[item.slug] ?? null,
        personalization,
        personalization_data: item.options,
      };
    });

    const engine = engineAdmin();
    const { data: created, error: createError } = await engine.rpc("create_order_with_items", {
      _order: {
        order_code: orderCode,
        request_id: input.requestId,
        request_hash: requestHash,
        customer_name: input.customer.name,
        customer_email: input.customer.email.toLowerCase(),
        customer_phone: input.customer.phone,
        address_cep: normalizedAddress.cep,
        address_street: input.address.street,
        address_number: input.address.number,
        address_complement: input.address.complement,
        address_neighborhood: input.address.district,
        address_city: input.address.city,
        address_state: input.address.state,
        shipping_method: quote.selectedShippingOption.service_name,
        shipping_company: quote.selectedShippingOption.provider ?? null,
        shipping_days: quote.selectedShippingOption.estimated_delivery_days ?? null,
        shipping_price: quote.shipping,
        subtotal: quote.subtotal,
        expected_subtotal: quote.subtotal,
        expected_discount: quote.discount,
        expected_shipping: quote.shipping,
        expected_total: quote.total,
        coupon_code: quote.couponCode,
        customer_notes: input.customerNotes,
        accepted_privacy: input.acceptedPrivacy,
        privacy_consent_at: privacyConsentAt,
        source: "storefront",
        shipping_snapshot: shippingSnapshot,
        payment_method: paymentReady ? "mercadopago" : null,
      } as Json,
      _items: itemsPayload as unknown as Json,
    });

    if (createError) {
      if (createError.message.includes("PRICE_CHANGED")) {
        throw new Error("O preço, o cupom ou o frete mudou. Atualize o orçamento antes de pagar.");
      }
      if (createError.message.includes("ORDER_REQUEST_CONFLICT")) {
        throw new Error("Este identificador de pedido já foi utilizado com dados diferentes. Atualize o carrinho.");
      }
      console.error("PapeLemi engine order creation failed", {
        code: createError.code,
        message: createError.message.slice(0, 180),
      });
      throw new Error("Não foi possível registrar o pedido. Atualize a página e tente novamente.");
    }

    const createdOrder = created && typeof created === "object" && !Array.isArray(created)
      ? created as Record<string, Json>
      : {};
    const orderId = typeof createdOrder["id"] === "string" ? createdOrder["id"] : "";
    const orderTotal = Number(createdOrder["total"]);
    if (!orderId || !Number.isFinite(orderTotal)) {
      throw new Error("O banco não confirmou o registro do pedido. Consulte o atendimento antes de reenviar.");
    }
    if (Math.abs(orderTotal - quote.total) > 0.01) {
      throw new Error("O total confirmado pelo banco diverge do orçamento. Nenhuma cobrança foi iniciada.");
    }

    let initPoint: string | null = null;
    if (paymentReady) {
      const origin = safeOrigin(input.origin);
      const preference = await mpRequest<{ init_point?: string; sandbox_init_point?: string }>("/checkout/preferences", {
        method: "POST",
        idempotencyKey: "pref-" + orderId + "-1",
        body: JSON.stringify({
          external_reference: orderId,
          items: [{
            id: orderCode,
            title: "Pedido PapeLemi",
            quantity: 1,
            unit_price: orderTotal,
            currency_id: "BRL",
          }],
          notification_url: origin + "/api/public/mercadopago-webhook",
          back_urls: {
            success: origin + "/pedido/" + orderId + "?payment=success",
            pending: origin + "/pedido/" + orderId + "?payment=pending",
            failure: origin + "/pedido/" + orderId + "?payment=failure",
          },
          auto_return: "approved",
        }),
      });
      initPoint = preference.init_point ?? preference.sandbox_init_point ?? null;
      if (!initPoint) throw new Error("O pedido foi registrado, mas o link de pagamento não foi retornado. Tente novamente pelo atendimento.");
    }

    return {
      orderId,
      orderCode,
      initPoint,
      total: orderTotal,
      paymentReady,
    };
  });

export const getOrderStatus = createServerFn({ method: "GET" })
  .validator(z.object({ orderId: z.string().uuid() }))
  .handler(async ({ data }) => {
    const engine = engineAdmin();
    const readOrder = () => engine
      .from("orders")
      .select("status,total,payment_status")
      .eq("id", data.orderId)
      .maybeSingle();

    const { data: initial, error } = await readOrder();
    if (error || !initial) throw new Error("Pedido não encontrado.");

    if (mpConfigured() && initial.payment_status === "pending") {
      await confirmOrderByReference(data.orderId);
    }

    const { data: order, error: refreshError } = await readOrder();
    if (refreshError || !order) throw new Error("Não foi possível atualizar o status do pedido.");

    const status = order.payment_status === "approved"
      ? "paid"
      : !mpConfigured() && order.status === "pending"
        ? "received"
        : order.status;

    return { status, total: Number(order.total) };
  });

// ===== Administração (exige papel de admin) =====

type AdminCtx = { supabase: ReturnType<typeof publicClient>; userId: string };
async function requireAdmin(context: AdminCtx) {
  const { data } = await context.supabase.rpc("has_role", { _user_id: context.userId, _role: "admin" });
  if (!data) throw new Error("Acesso restrito ao administrador da loja");
}

export const getMyRole = createServerFn({ method: "GET" })
  .middleware([requireSupabaseAuth])
  .handler(async ({ context }) => {
    const { data } = await context.supabase.rpc("has_role", { _user_id: context.userId, _role: "admin" });
    return { isAdmin: Boolean(data) };
  });

export const listOrders = createServerFn({ method: "GET" })
  .middleware([requireSupabaseAuth])
  .handler(async ({ context }) => {
    await requireAdmin(context);
    // A tabela orders aceita acesso somente pelo servidor (service_role).
    // A autorização do usuário é validada antes de usar o cliente privilegiado.
    const { supabaseAdmin } = await import("@/integrations/supabase/client.server");
    const admin = supabaseAdmin as unknown as SupabaseClient<Database>;
    const { data, error } = await admin
      .from("orders")
      .select("*")
      .eq("store_key", "papelemi")
      .order("created_at", { ascending: false })
      .limit(200);
    if (error) throw new Error(error.message);
    return data ?? [];
  });

export const listCustomers = createServerFn({ method: "GET" })
  .middleware([requireSupabaseAuth])
  .handler(async ({ context }) => {
    await requireAdmin(context);
    const { supabaseAdmin } = await import("@/integrations/supabase/client.server");
    const admin = supabaseAdmin as unknown as SupabaseClient<Database>;
    const pageSize = 1000;
    const maxRows = 20000;
    const customerRows: Record<string, unknown>[] = [];
    let customersTruncated = false;

    for (let offset = 0; offset < maxRows; offset += pageSize) {
      const { data, error } = await admin.from("customers")
        .select("id,name,email,phone,whatsapp,city,state,source,status,tags,notes,created_at,updated_at")
        .eq("store_key", "papelemi")
        .order("updated_at", { ascending: false })
        .range(offset, offset + pageSize - 1);
      if (error) throw new Error(error.message);
      const page = (data ?? []) as Record<string, unknown>[];
      customerRows.push(...page);
      if (page.length < pageSize) break;
      if (offset + page.length >= maxRows) customersTruncated = true;
    }

    const orderStats = new Map<string, { count: number; firstOrderAt: string; lastOrderAt: string; lastOrderStatus: string }>();
    let scannedOrders = 0;
    let ordersTruncated = false;
    for (let offset = 0; offset < maxRows; offset += pageSize) {
      const { data, error } = await admin.from("orders")
        .select("customer_id,status,created_at")
        .eq("store_key", "papelemi")
        .order("created_at", { ascending: false })
        .range(offset, offset + pageSize - 1);
      if (error) throw new Error(error.message);
      const page = (data ?? []) as Record<string, unknown>[];
      scannedOrders += page.length;
      for (const row of page) {
        const customerId = String(row["customer_id"] ?? "");
        if (!customerId) continue;
        const createdAt = String(row["created_at"] ?? "");
        const status = String(row["status"] ?? "");
        const current = orderStats.get(customerId);
        if (!current) {
          orderStats.set(customerId, { count: 1, firstOrderAt: createdAt, lastOrderAt: createdAt, lastOrderStatus: status });
          continue;
        }
        current.count += 1;
        if (createdAt && (!current.firstOrderAt || createdAt < current.firstOrderAt)) current.firstOrderAt = createdAt;
        if (createdAt >= current.lastOrderAt) {
          current.lastOrderAt = createdAt;
          current.lastOrderStatus = status;
        }
      }
      if (page.length < pageSize) break;
      if (offset + page.length >= maxRows) ordersTruncated = true;
    }

    return {
      customers: customerRows.map((row) => {
        const id = String(row["id"] ?? "");
        const stats = orderStats.get(id);
        const createdAt = String(row["created_at"] ?? row["updated_at"] ?? "");
        return {
          id,
          email: String(row["email"] ?? ""),
          name: String(row["name"] ?? ""),
          phone: String(row["phone"] ?? ""),
          whatsapp: String(row["whatsapp"] ?? ""),
          ordersCount: stats?.count ?? 0,
          firstOrderAt: stats?.firstOrderAt ?? createdAt,
          lastOrderAt: stats?.lastOrderAt ?? createdAt,
          lastOrderStatus: stats?.lastOrderStatus ?? "no_orders",
          city: String(row["city"] ?? ""),
          state: String(row["state"] ?? ""),
          source: String(row["source"] ?? ""),
          status: String(row["status"] ?? "active"),
          tags: Array.isArray(row["tags"]) ? row["tags"].map((tag) => String(tag)) : [],
          notes: String(row["notes"] ?? ""),
        };
      }),
      scannedOrders,
      truncated: customersTruncated || ordersTruncated,
    };
  });

const customerInput = z.object({
  id: z.string().uuid().optional(),
  name: z.string().trim().min(2).max(120),
  email: z.string().trim().max(254).refine((value) => value === "" || /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(value), "E-mail inválido").default(""),
  phone: z.string().trim().max(40).default(""),
  whatsapp: z.string().trim().max(40).default(""),
  city: z.string().trim().max(100).default(""),
  state: z.string().trim().max(2).default(""),
  status: z.enum(["active", "inactive"]).default("active"),
  tags: z.array(z.string().trim().min(1).max(32)).max(20).default([]),
  notes: z.string().trim().max(2000).default(""),
});

export const saveCustomer = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .validator(customerInput)
  .handler(async ({ context, data }) => {
    await requireAdmin(context);
    const { supabaseAdmin } = await import("@/integrations/supabase/client.server");
    const admin = supabaseAdmin as unknown as SupabaseClient<Database>;
    const email = data.email || null;
    const values = {
      store_key: "papelemi",
      name: data.name,
      email,
      email_normalized: email ? email.toLowerCase() : null,
      phone: data.phone || null,
      whatsapp: data.whatsapp || null,
      city: data.city || null,
      state: data.state.toUpperCase() || null,
      status: data.status,
      tags: data.tags,
      notes: data.notes || null,
      updated_at: new Date().toISOString(),
    };

    const result = data.id
      ? await admin.from("customers").update(values).eq("id", data.id).eq("store_key", "papelemi").select("id").maybeSingle()
      : await admin.from("customers").insert({ ...values, created_by: context.userId, source: "admin" }).select("id").single();

    if (result.error?.code === "23505") {
      throw new Error("Já existe um cliente da PapeLemi com esse e-mail.");
    }
    if (result.error) throw new Error(result.error.message);
    if (!result.data?.id) throw new Error("Cliente não encontrado ou fora da PapeLemi.");
    return { id: result.data.id };
  });

const orderDetailInput = z.object({ id: z.string().uuid() });

export const getOrderDetails = createServerFn({ method: "GET" })
  .middleware([requireSupabaseAuth])
  .validator(orderDetailInput)
  .handler(async ({ context, data }) => {
    await requireAdmin(context);
    const { supabaseAdmin } = await import("@/integrations/supabase/client.server");
    const admin = supabaseAdmin as unknown as SupabaseClient<OrderLifecycleDatabase>;
    const { data: order, error: orderError } = await admin.from("orders")
      .select("*")
      .eq("id", data.id)
      .eq("store_key", "papelemi")
      .maybeSingle();
    if (orderError) throw new Error(orderError.message);
    if (!order) throw new Error("Pedido não encontrado nesta loja.");
    const { data: items, error: itemsError } = await admin.from("order_items")
      .select("id,line_number,product_name,product_slug,product_image,quantity,unit_price,line_total,personalization")
      .eq("order_id", data.id)
      .eq("store_key", "papelemi")
      .order("line_number", { ascending: true });
    if (itemsError) throw new Error(itemsError.message);
    const { data: history, error: historyError } = await admin.from("order_status_history")
      .select("id,from_status,to_status,note,changed_by,created_at")
      .eq("store_key", "papelemi")
      .eq("order_id", data.id)
      .order("created_at", { ascending: true });
    if (historyError) throw new Error(historyError.message);
    return { order, items: items ?? [], history: history ?? [] };
  });

const orderStatusUpdateInput = z.object({
  id: z.string().uuid(),
  status: z.enum(["pending", "paid", "confirmed", "processing", "shipped", "delivered", "cancelled"]),
  trackingCode: z.string().trim().min(4).max(120).optional(),
  trackingCarrier: z.string().trim().max(120).optional(),
  trackingUrl: z.string().trim().url().max(500).optional(),
  note: z.string().trim().max(1000).optional(),
});

export const setOrderStatus = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .validator(orderStatusUpdateInput)
  .handler(async ({ context, data }) => {
    await requireAdmin(context);
    const { supabaseAdmin } = await import("@/integrations/supabase/client.server");
    const admin = supabaseAdmin as unknown as SupabaseClient<OrderLifecycleDatabase>;
    const { data: current, error: currentError } = await admin.from("orders")
      .select("*")
      .eq("id", data.id)
      .eq("store_key", "papelemi")
      .maybeSingle();
    if (currentError) throw new Error(currentError.message);
    if (!current) throw new Error("Pedido não encontrado nesta loja.");
    const trackingCode = data.trackingCode ?? current.tracking_code ?? null;
    if (data.status === "shipped" && !trackingCode) {
      throw new Error("Informe o código de rastreio antes de marcar o pedido como enviado.");
    }
    const { error } = await admin.rpc("admin_update_order", {
      _actor_id: context.userId,
      _order_id: data.id,
      _status: data.status,
      _shipping_method: current.shipping_method ?? "A combinar",
      _shipping_company: current.shipping_company ?? null,
      _shipping_days: current.shipping_days ?? null,
      _shipping_price: Number(current.shipping ?? current.shipping_price ?? 0),
      _tracking_code: trackingCode,
      _tracking_carrier: data.trackingCarrier ?? current.tracking_carrier ?? null,
      _tracking_url: data.trackingUrl ?? current.tracking_url ?? null,
      _notes: data.note ?? current.notes ?? null,
    });
    if (error) throw new Error(error.message);
    return { ok: true, orderCode: current.order_code };
  });

const productInput = productAdminSchema;

export const listAdminProducts = createServerFn({ method: "GET" })
  .middleware([requireSupabaseAuth])
  .handler(async ({ context }) => {
    await requireAdmin(context);
    const client = context.supabase as unknown as SupabaseClient<CatalogLifecycleDatabase>;
    const { productFromRow } = await import("@/lib/catalog.repository.server");
    const { data, error } = await client.from("products").select("*").eq("store_key", "papelemi").order("name");
    if (error) throw new Error(error.message);
    return (data ?? []).map((row) => ({ ...productFromRow(row), minQty: row.min_qty ?? null, archivedAt: row.archived_at }));
  });

export const saveProduct = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .validator(productInput)
  .handler(async ({ context, data: p }) => {
    await requireAdmin(context);
    const client = context.supabase as unknown as SupabaseClient<CatalogLifecycleDatabase>;
    const { data: category, error: categoryError } = await client.from("categories").select("slug,archived_at")
      .eq("store_key", "papelemi").eq("slug", p.categorySlug).maybeSingle();
    if (categoryError) throw new Error(categoryError.message);
    if (!category || category.archived_at) throw new Error("Escolha uma categoria existente e não arquivada.");
    const values = {
      store_key: "papelemi",
      slug: p.slug,
      category_slug: p.categorySlug,
      name: p.name,
      description: p.description,
      images: p.images,
      price: p.price,
      promo_price: p.promoPrice,
      colors: p.colors,
      sizes: p.sizes,
      finishes: p.finishes,
      production_days: p.productionDays,
      stock: p.stock,
      published: p.published,
      best_seller: p.bestSeller,
      personalizable: p.personalizable,
      min_qty: p.minQty,
      personalization: p.personalization as Json,
      weight_kg: p.weightKg,
      length_cm: p.lengthCm,
      width_cm: p.widthCm,
      height_cm: p.heightCm,
      requires_shipping: p.requiresShipping,
    };

    if (p.originalSlug && p.originalSlug !== p.slug) {
      const { data, error } = await client.from("products").update(values)
        .eq("store_key", "papelemi").eq("slug", p.originalSlug).select("slug").maybeSingle();
      if (error) throw new Error(error.message);
      if (!data) throw new Error("O produto original não foi encontrado para renomeação.");
    } else {
      const { error } = await client.from("products").upsert(values, { onConflict: "store_key,slug" });
      if (error) throw new Error(error.message);
    }
    return { ok: true };
  });

export const setProductPublished = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .validator(z.object({ slug: z.string().min(2).max(80), published: z.boolean() }))
  .handler(async ({ context, data }) => {
    await requireAdmin(context);
    const client = context.supabase as unknown as SupabaseClient<CatalogLifecycleDatabase>;
    const { data: updated, error } = await client.from("products").update({ published: data.published })
      .eq("store_key", "papelemi").eq("slug", data.slug).is("archived_at", null).select("slug").maybeSingle();
    if (error) throw new Error(error.message);
    if (!updated) throw new Error("Produto não encontrado ou arquivado.");
    return { ok: true };
  });

export const archiveProduct = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .validator(z.object({ slug: z.string().min(2).max(80) }))
  .handler(async ({ context, data }) => {
    await requireAdmin(context);
    const client = context.supabase as unknown as SupabaseClient<CatalogLifecycleDatabase>;
    const { data: updated, error } = await client.from("products").update({ archived_at: new Date().toISOString() })
      .eq("store_key", "papelemi").eq("slug", data.slug).is("archived_at", null).select("slug").maybeSingle();
    if (error) throw new Error(error.message);
    if (!updated) throw new Error("Produto não encontrado ou já arquivado.");
    return { ok: true };
  });

export const restoreProduct = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .validator(z.object({ slug: z.string().min(2).max(80) }))
  .handler(async ({ context, data }) => {
    await requireAdmin(context);
    const client = context.supabase as unknown as SupabaseClient<CatalogLifecycleDatabase>;
    const { data: updated, error } = await client.from("products").update({ archived_at: null })
      .eq("store_key", "papelemi").eq("slug", data.slug).not("archived_at", "is", null).select("slug").maybeSingle();
    if (error) throw new Error(error.message);
    if (!updated) throw new Error("Produto não encontrado ou já restaurado.");
    return { ok: true };
  });

export const deleteProduct = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .validator(z.object({ slug: z.string().min(2).max(80) }))
  .handler(async ({ context, data }) => {
    await requireAdmin(context);
    const { supabaseAdmin } = await import("@/integrations/supabase/client.server");
    const admin = supabaseAdmin as unknown as SupabaseClient<Database>;
    const { data: references, error: referenceError } = await admin.from("order_items")
      .select("id").eq("store_key", "papelemi").eq("product_slug", data.slug).limit(1);
    if (referenceError) throw new Error(referenceError.message);
    if (references?.length) throw new Error("Este produto aparece em pedidos históricos e não pode ser excluído. Mantenha-o arquivado.");
    const lifecycleClient = supabaseAdmin as unknown as SupabaseClient<CatalogLifecycleDatabase>;
    const { data: deleted, error } = await lifecycleClient.from("products").delete()
      .eq("store_key", "papelemi").eq("slug", data.slug).not("archived_at", "is", null).select("slug").maybeSingle();
    if (error) throw new Error(error.message);
    if (!deleted) throw new Error("Somente produtos arquivados e sem pedidos podem ser excluídos.");
    return { ok: true };
  });

const categoryInput = categoryAdminSchema;

export const listAdminCategories = createServerFn({ method: "GET" })
  .middleware([requireSupabaseAuth])
  .handler(async ({ context }) => {
    await requireAdmin(context);
    const client = context.supabase as unknown as SupabaseClient<CatalogLifecycleDatabase>;
    const { data, error } = await client.from("categories").select("*").eq("store_key", "papelemi").order("sort").order("name");
    if (error) throw new Error(error.message);
    return data ?? [];
  });

export const saveCategory = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .validator(categoryInput)
  .handler(async ({ context, data: c }) => {
    await requireAdmin(context);
    const client = context.supabase as unknown as SupabaseClient<CatalogLifecycleDatabase>;
    const values = { store_key: "papelemi", slug: c.slug, name: c.name, description: c.description, image: c.image, sort: c.sort, active: c.active };
    if (c.originalSlug && c.originalSlug !== c.slug) {
      const { data, error } = await client.from("categories").update(values)
        .eq("store_key", "papelemi").eq("slug", c.originalSlug).select("slug").maybeSingle();
      if (error) throw new Error(error.message);
      if (!data) throw new Error("A categoria original não foi encontrada para renomeação.");
    } else {
      const { error } = await client.from("categories").upsert(values, { onConflict: "store_key,slug" });
      if (error) throw new Error(error.message);
    }
    return { ok: true };
  });

export const setCategoryActive = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .validator(z.object({ slug: z.string().min(2).max(80), active: z.boolean() }))
  .handler(async ({ context, data }) => {
    await requireAdmin(context);
    const client = context.supabase as unknown as SupabaseClient<CatalogLifecycleDatabase>;
    const { data: updated, error } = await client.from("categories").update({ active: data.active })
      .eq("store_key", "papelemi").eq("slug", data.slug).is("archived_at", null).select("slug").maybeSingle();
    if (error) throw new Error(error.message);
    if (!updated) throw new Error("Categoria não encontrada ou arquivada.");
    return { ok: true };
  });

export const archiveCategory = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .validator(z.object({ slug: z.string().min(2).max(80) }))
  .handler(async ({ context, data }) => {
    await requireAdmin(context);
    const client = context.supabase as unknown as SupabaseClient<CatalogLifecycleDatabase>;
    const { data: updated, error } = await client.from("categories").update({ archived_at: new Date().toISOString() })
      .eq("store_key", "papelemi").eq("slug", data.slug).is("archived_at", null).select("slug").maybeSingle();
    if (error) throw new Error(error.message);
    if (!updated) throw new Error("Categoria não encontrada ou já arquivada.");
    return { ok: true };
  });

export const restoreCategory = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .validator(z.object({ slug: z.string().min(2).max(80) }))
  .handler(async ({ context, data }) => {
    await requireAdmin(context);
    const client = context.supabase as unknown as SupabaseClient<CatalogLifecycleDatabase>;
    const { data: updated, error } = await client.from("categories").update({ archived_at: null })
      .eq("store_key", "papelemi").eq("slug", data.slug).not("archived_at", "is", null).select("slug").maybeSingle();
    if (error) throw new Error(error.message);
    if (!updated) throw new Error("Categoria não encontrada ou já restaurada.");
    return { ok: true };
  });

export const deleteCategory = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .validator(z.object({ slug: z.string().min(2).max(80) }))
  .handler(async ({ context, data }) => {
    await requireAdmin(context);
    const client = context.supabase as unknown as SupabaseClient<CatalogLifecycleDatabase>;
    const { count, error: productsError } = await client.from("products").select("slug", { count: "exact", head: true })
      .eq("store_key", "papelemi").eq("category_slug", data.slug);
    if (productsError) throw new Error(productsError.message);
    if ((count ?? 0) > 0) throw new Error("Esta categoria possui produtos vinculados. Mova ou exclua os produtos antes de removê-la.");
    const { error } = await client.from("categories").delete().eq("store_key", "papelemi").eq("slug", data.slug);
    if (error) throw new Error(error.message);
    return { ok: true };
  });

export const listAdminPhrases = createServerFn({ method: "GET" })
  .middleware([requireSupabaseAuth])
  .handler(async ({ context }) => {
    await requireAdmin(context);
    const { data, error } = await context.supabase.from("curated_phrases").select("*").eq("store_key", "papelemi").order("created_at", { ascending: false });
    if (error) throw new Error(error.message);
    return data ?? [];
  });

export const savePhrase = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .validator(z.object({
    id: z.string().uuid().optional(),
    phrase: z.string().trim().min(3).max(220),
    occasion: z.string().trim().max(60).default(""),
    active: z.boolean().default(true),
  }))
  .handler(async ({ context, data: p }) => {
    await requireAdmin(context);
    const row = { store_key: "papelemi", phrase: p.phrase, occasion: p.occasion, active: p.active };
    const { error } = p.id
      ? await context.supabase.from("curated_phrases").update(row).eq("store_key", "papelemi").eq("id", p.id)
      : await context.supabase.from("curated_phrases").insert(row);
    if (error) throw new Error(error.message);
    return { ok: true };
  });

export const deletePhrase = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .validator(z.object({ id: z.string().uuid() }))
  .handler(async ({ context, data }) => {
    await requireAdmin(context);
    const { error } = await context.supabase.from("curated_phrases").delete().eq("store_key", "papelemi").eq("id", data.id);
    if (error) throw new Error(error.message);
    return { ok: true };
  });

export const listAdminCoupons = createServerFn({ method: "GET" })
  .middleware([requireSupabaseAuth])
  .handler(async ({ context }) => {
    await requireAdmin(context);
    const { data, error } = await context.supabase.from("coupons").select("*").eq("store_key", "papelemi").order("code");
    if (error) throw new Error(error.message);
    return data ?? [];
  });

export const saveCoupon = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .validator(z.object({
    code: z.string().trim().min(2).max(40).regex(/^[A-Z0-9]+$/, "Use letras maiúsculas e números"),
    percent: z.number().int().min(1).max(90),
    active: z.boolean().default(true),
  }))
  .handler(async ({ context, data: c }) => {
    await requireAdmin(context);
    const { error } = await context.supabase.from("coupons").upsert({ store_key: "papelemi", code: c.code, percent: c.percent, active: c.active }, { onConflict: "store_key,code" });
    if (error) throw new Error(error.message);
    return { ok: true };
  });

export const deleteCoupon = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .validator(z.object({ code: z.string().min(2).max(40) }))
  .handler(async ({ context, data }) => {
    await requireAdmin(context);
    const { error } = await context.supabase.from("coupons").delete().eq("store_key", "papelemi").eq("code", data.code);
    if (error) throw new Error(error.message);
    return { ok: true };
  });


// ===== Administração de fretes — sempre limitada ao tenant PapeLemi =====

export const listShippingSettings = createServerFn({ method: "GET" })
  .middleware([requireSupabaseAuth])
  .handler(async ({ context }) => {
    await requireAdmin(context);
    const { supabaseAdmin } = await import("@/integrations/supabase/client.server");
    const admin = supabaseAdmin as unknown as SupabaseClient<Database>;
    const { data, error } = await admin.from("shipping_settings")
      .select("*").eq("store_key", "papelemi").eq("singleton", true).maybeSingle();
    if (error) throw new Error(error.message);
    return data;
  });

export const updateShippingSettings = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .validator(z.object({
    id: z.string().uuid(),
    origin_zip_code: z.string().trim().regex(/^(?:[0-9]{8})?$/).optional(),
    is_enabled: z.boolean().optional(),
    default_box_weight_kg: z.number().positive().max(30).optional(),
    default_box_length_cm: z.number().positive().max(200).optional(),
    default_box_width_cm: z.number().positive().max(200).optional(),
    default_box_height_cm: z.number().positive().max(200).optional(),
    handling_fee: z.number().min(0).max(10000).optional(),
    shipping_markup_percentage: z.number().min(0).max(100).optional(),
    pickup_enabled: z.boolean().optional(),
    pickup_label: z.string().trim().min(1).max(80).optional(),
    pickup_address: z.string().trim().max(240).optional(),
    pickup_instructions: z.string().trim().max(500).optional(),
    free_shipping_enabled: z.boolean().optional(),
    free_shipping_threshold: z.number().min(0).max(100000).optional(),
  }))
  .handler(async ({ context, data }) => {
    await requireAdmin(context);
    const { supabaseAdmin } = await import("@/integrations/supabase/client.server");
    const admin = supabaseAdmin as unknown as SupabaseClient<Database>;
    const { id, ...values } = data;
    const patch = Object.fromEntries(
      Object.entries(values).filter(([, value]) => value !== undefined),
    ) as Database["public"]["Tables"]["shipping_settings"]["Update"];
    patch.updated_at = new Date().toISOString();
    const { error } = await admin.from("shipping_settings")
      .update(patch)
      .eq("id", id).eq("store_key", "papelemi");
    if (error) throw new Error(error.message);
    return { ok: true };
  });

export const listShippingProviders = createServerFn({ method: "GET" })
  .middleware([requireSupabaseAuth])
  .handler(async ({ context }) => {
    await requireAdmin(context);
    const { supabaseAdmin } = await import("@/integrations/supabase/client.server");
    const admin = supabaseAdmin as unknown as SupabaseClient<Database>;
    const { data, error } = await admin.from("shipping_providers")
      .select("id,provider_name,provider_code,is_active,endpoint_url,api_key,api_secret")
      .eq("store_key", "papelemi").order("provider_name");
    if (error) throw new Error(error.message);
    return (data ?? []).map((provider) => ({
      id: provider.id,
      provider_name: provider.provider_name,
      provider_code: provider.provider_code,
      is_active: provider.is_active,
      endpoint_url: provider.endpoint_url,
      has_api_key: Boolean(provider.api_key),
      has_api_secret: Boolean(provider.api_secret),
    }));
  });

export const updateShippingProvider = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .validator(z.object({
    id: z.string().uuid(),
    apiKey: z.string().trim().max(2000).optional(),
    apiSecret: z.string().trim().max(2000).optional(),
    endpointUrl: z.string().url().max(500).nullable().optional(),
    isActive: z.boolean().optional(),
  }))
  .handler(async ({ context, data }) => {
    await requireAdmin(context);
    const { supabaseAdmin } = await import("@/integrations/supabase/client.server");
    const admin = supabaseAdmin as unknown as SupabaseClient<Database>;
    const { data: current, error: readError } = await admin.from("shipping_providers")
      .select("provider_code,api_key,endpoint_url").eq("id", data.id).eq("store_key", "papelemi").single();
    if (readError || !current) throw new Error("Provedor não encontrado.");

    const nextKey = data.apiKey?.trim() || current.api_key;
    const nextEndpoint = data.endpointUrl !== undefined ? data.endpointUrl : current.endpoint_url;
    if (data.isActive === true && current.provider_code === "melhor_envio" && (!nextKey || !nextEndpoint)) {
      throw new Error("Configure a API Key e o endpoint antes de ativar o Melhor Envio.");
    }

    const patch: Database["public"]["Tables"]["shipping_providers"]["Update"] = {
      updated_at: new Date().toISOString(),
    };
    if (data.apiKey?.trim()) patch.api_key = data.apiKey.trim();
    if (data.apiSecret?.trim()) patch.api_secret = data.apiSecret.trim();
    if (data.endpointUrl !== undefined) patch.endpoint_url = data.endpointUrl;
    if (data.isActive !== undefined) patch.is_active = data.isActive;

    const { error } = await admin.from("shipping_providers").update(patch)
      .eq("id", data.id).eq("store_key", "papelemi");
    if (error) throw new Error(error.message);
    return { ok: true };
  });

export const listShippingRules = createServerFn({ method: "GET" })
  .middleware([requireSupabaseAuth])
  .handler(async ({ context }) => {
    await requireAdmin(context);
    const { supabaseAdmin } = await import("@/integrations/supabase/client.server");
    const admin = supabaseAdmin as unknown as SupabaseClient<Database>;
    const { data, error } = await admin.from("shipping_rules").select("*")
      .eq("store_key", "papelemi").order("priority", { ascending: false });
    if (error) throw new Error(error.message);
    return data ?? [];
  });

export const saveShippingRule = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .validator(z.object({
    id: z.string().uuid().optional(),
    rule_name: z.string().trim().min(2).max(100),
    condition_type: z.enum(["min_cart_value", "specific_state", "zip_code_range"]),
    condition_value: z.record(z.string(), z.unknown()),
    discount_type: z.enum(["free_shipping", "fixed_discount", "percentage_discount"]),
    discount_value: z.number().min(0).max(100000),
    is_active: z.boolean(),
    priority: z.number().int().min(-1000).max(1000),
  }))
  .handler(async ({ context, data }) => {
    await requireAdmin(context);
    const { supabaseAdmin } = await import("@/integrations/supabase/client.server");
    const admin = supabaseAdmin as unknown as SupabaseClient<Database>;
    const { id, ...values } = data;
    const row = {
      ...values,
      condition_value: values.condition_value as Json,
      store_key: "papelemi",
      updated_at: new Date().toISOString(),
    };
    const { error } = id
      ? await admin.from("shipping_rules").update(row).eq("id", id).eq("store_key", "papelemi")
      : await admin.from("shipping_rules").insert(row);
    if (error) throw new Error(error.message);
    return { ok: true };
  });

export const deleteShippingRule = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .validator(z.object({ id: z.string().uuid() }))
  .handler(async ({ context, data }) => {
    await requireAdmin(context);
    const { supabaseAdmin } = await import("@/integrations/supabase/client.server");
    const admin = supabaseAdmin as unknown as SupabaseClient<Database>;
    const { error } = await admin.from("shipping_rules").delete()
      .eq("id", data.id).eq("store_key", "papelemi");
    if (error) throw new Error(error.message);
    return { ok: true };
  });

export const listShippingAuditLogs = createServerFn({ method: "GET" })
  .middleware([requireSupabaseAuth])
  .handler(async ({ context }) => {
    await requireAdmin(context);
    const { supabaseAdmin } = await import("@/integrations/supabase/client.server");
    const admin = supabaseAdmin as unknown as SupabaseClient<Database>;
    const { data, error } = await admin.from("shipping_audit_logs").select("*")
      .eq("store_key", "papelemi").order("created_at", { ascending: false }).limit(50);
    if (error) throw new Error(error.message);
    return data ?? [];
  });
