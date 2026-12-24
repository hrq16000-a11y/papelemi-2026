import { QueryClient } from "@tanstack/react-query";
import { createRouter } from "@tanstack/react-router";
import { describe, expect, it } from "vitest";
import { CANONICAL_ORIGIN } from "@/emp-orio/lib/urls";
import { routeTree } from "@/routeTree.gen";
import { Route } from "@/routes/admin";
import { EXECUTIVE_NAV } from "@/emp-orio/lib/executiveNavigation";
import adminEngineSource from "@/emp-orio/EmporioAdminApp.jsx?raw";

describe("PapeLemi Emporio admin route", () => {
  it("registers the admin entry with private-page metadata", () => {
    const router = createRouter({ routeTree, context: { queryClient: new QueryClient() } });

    expect(router.matchRoutes("/admin").some((match) => match.routeId.startsWith("/admin"))).toBe(true);
    expect(Route.options.component).toBeTypeOf("function");
    expect(Route.options.head).toBeTypeOf("function");
    expect(Route.options.head?.().meta).toContainEqual({ name: "robots", content: "noindex, nofollow" });
  });

  it("resolves direct links to the same admin entry and splat", () => {
    const router = createRouter({ routeTree, context: { queryClient: new QueryClient() } });
    for (const path of ["/admin/login", "/admin/produtos/novo", "/admin/produtos/item", "/admin/kits/novo", "/admin/kits/item"]) {
      const ids = router.matchRoutes(path).map((match) => match.routeId);
      expect(ids).toContain("/admin");
      expect(ids).toContain("/admin/$");
    }
  });

  it("retains every declared sidebar destination in the original motor", () => {
    const paths = [...adminEngineSource.matchAll(/<Route\s+path="([^"]+)"/g)]
      .map((match) => match[1].startsWith("/") ? match[1] : "/admin/" + match[1]);
    expect(EXECUTIVE_NAV.flatMap((group) => group.items).length).toBeGreaterThan(100);
    for (const group of EXECUTIVE_NAV) for (const item of group.items) {
      expect(paths, item.path).toContain(item.path);
    }
  });

  it("uses the PapeLemi canonical origin in the imported engine", () => {
    expect(CANONICAL_ORIGIN).toBe("https://www.papelemi.com.br");
  });
});
