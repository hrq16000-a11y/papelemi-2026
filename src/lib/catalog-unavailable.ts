import { createMiddleware } from "@tanstack/react-start";

const UNAVAILABLE_HEADER = "x-papelemi-catalog-unavailable";

// Only a loader's explicit unavailable result emits this response marker.
// No request header or query parameter participates in the decision.
export function catalogUnavailableHeaders(): Record<string, string> {
  return {
    [UNAVAILABLE_HEADER]: "1",
    "Cache-Control": "no-store",
    "Retry-After": "300",
    "X-Robots-Tag": "noindex",
  };
}

export function applyCatalogUnavailableStatus(response: Response): Response {
  if (response.headers.get(UNAVAILABLE_HEADER) !== "1") return response;
  const headers = new Headers(response.headers);
  headers.delete(UNAVAILABLE_HEADER);
  headers.set("Cache-Control", "no-store");
  headers.set("Retry-After", "300");
  headers.set("X-Robots-Tag", "noindex");
  // Do not mask a separate rendering failure or other existing non-200 status.
  return new Response(response.body, {
    status: response.status === 200 ? 503 : response.status,
    statusText: response.status === 200 ? "Service Unavailable" : response.statusText,
    headers,
  });
}

// Scoped exclusively to the product and category page routes. In this Start
// version SSR status comes from the router response, not a server-function
// status alone. Reuse the rendered body instead of fetching the catalog twice.
export const catalogUnavailableMiddleware = createMiddleware().server(async ({ next }) => {
  const result = await next();
  return { ...result, response: applyCatalogUnavailableStatus(result.response) };
});
