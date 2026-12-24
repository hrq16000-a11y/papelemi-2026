import { useRouterState } from "@tanstack/react-router";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import {
  Outlet,
  Link,
  createRootRouteWithContext,
  useRouter,
  HeadContent,
  Scripts,
  type ErrorComponentProps,
} from "@tanstack/react-router";
import { useEffect, type ReactNode } from "react";

import appCss from "../styles.css?url";
import { reportLovableError } from "../lib/lovable-error-reporting";
import { CartProvider } from "../lib/cart";
import { rootCatalogLoaderOptions, RootCatalogProvider } from "../lib/catalog-root-router";
import { isPublicCatalogPath, isRootCatalogEnabled } from "../lib/catalog-root-snapshot";
import { getCatalog } from "../lib/shop.functions";

import { Header } from "../components/store/Header";
import { Footer } from "../components/store/Footer";
import { Toaster } from "../components/ui/sonner";

// Public deployment opt-in only. No URL/search parameter can enable this.
const ROOT_CATALOG_FLAG = import.meta.env["VITE_PAPELEMI_ENGINE_CATALOG_SSR"];

function NotFoundComponent() {
  return (
    <div className="flex min-h-screen items-center justify-center bg-background px-4">
      <div className="max-w-md text-center">
        <h1 className="text-7xl font-bold text-foreground">404</h1>
        <h2 className="mt-4 text-xl font-semibold text-foreground">Página não encontrada</h2>
        <p className="mt-2 text-sm text-muted-foreground">
          A página que você procura não existe ou mudou de lugar.
        </p>
        <div className="mt-6">
          <Link
            to="/"
            className="inline-flex items-center justify-center rounded-md bg-primary px-4 py-2 text-sm font-medium text-primary-foreground transition-colors hover:bg-primary/90"
          >
            Voltar ao início
          </Link>
        </div>
      </div>
    </div>
  );
}

function ErrorComponent({ error, reset }: ErrorComponentProps) {
  console.error(error);
  const router = useRouter();
  useEffect(() => {
    reportLovableError(error, { boundary: "tanstack_root_error_component" });
  }, [error]);

  return (
    <div className="flex min-h-screen items-center justify-center bg-background px-4">
      <div className="max-w-md text-center">
        <h1 className="text-xl font-semibold tracking-tight text-foreground">
          This page didn't load
        </h1>
        <p className="mt-2 text-sm text-muted-foreground">
          Something went wrong on our end. You can try refreshing or head back home.
        </p>
        <div className="mt-6 flex flex-wrap justify-center gap-2">
          <button
            onClick={() => {
              router.invalidate();
              reset();
            }}
            className="inline-flex items-center justify-center rounded-md bg-primary px-4 py-2 text-sm font-medium text-primary-foreground transition-colors hover:bg-primary/90"
          >
            Try again
          </button>
          <a
            href="/"
            className="inline-flex items-center justify-center rounded-md border border-input bg-background px-4 py-2 text-sm font-medium text-foreground transition-colors hover:bg-accent"
          >
            Voltar ao início
          </a>
        </div>
      </div>
    </div>
  );
}

export const Route = createRootRouteWithContext<{ queryClient: QueryClient }>()({
  ...rootCatalogLoaderOptions(ROOT_CATALOG_FLAG, getCatalog),
  head: () => ({
    // Replace these placeholders with the app's name and description when first building the app.
    // Each content route, / included, must still set its own head(). Never add og:image or
    // twitter:image here: every page without its own would inherit the root's preview image.
    meta: [
      { charSet: "utf-8" },
      { name: "viewport", content: "width=device-width, initial-scale=1" },
      { title: "PapeLemi — Papelaria com afeto" },
      { name: "description", content: "Papelaria personalizada, presentes, lembranças e brindes feitos com carinho." },
      { name: "author", content: "PapeLemi" },
      { property: "og:title", content: "PapeLemi — Papelaria com afeto" },
      { property: "og:description", content: "Papelaria personalizada, presentes, lembranças e brindes feitos com carinho." },
      { property: "og:type", content: "website" },
      { name: "twitter:card", content: "summary_large_image" },
    ],
    links: [
      {
        rel: "stylesheet",
        href: appCss,
      },
      { rel: "preload", href: "/fonts/papelemi/dm-serif-display-latin.woff2", as: "font", type: "font/woff2", crossOrigin: "anonymous" },
      { rel: "preload", href: "/fonts/papelemi/dm-sans-latin.woff2", as: "font", type: "font/woff2", crossOrigin: "anonymous" },
      { rel: "icon", href: "/favicon.ico", type: "image/x-icon" },
    ],
  }),
  shellComponent: RootShell,
  component: RootComponent,
  notFoundComponent: NotFoundComponent,
  errorComponent: ErrorComponent,
});

function RootShell({ children }: { children: ReactNode }) {
  return (
    <html lang="pt-BR">
      <head>
        <HeadContent />
      </head>
      <body>
        {children}
        <Scripts />
      </body>
    </html>
  );
}

function RootComponent() {
  const { queryClient } = Route.useRouteContext();
  const pathname = useRouterState({ select: (state) => isRootCatalogEnabled(ROOT_CATALOG_FLAG)
    ? state.resolvedLocation?.pathname ?? state.location.pathname
    : state.location.pathname });
  const loaderData = Route.useLoaderData();
  const isAdminRoute = pathname === "/admin" || pathname.startsWith("/admin/");
  const excludeCatalog = isRootCatalogEnabled(ROOT_CATALOG_FLAG) && !isPublicCatalogPath(pathname);

  // O motor importado possui seus próprios providers e notificações. Não
  // iniciar o carrinho/catálogo público ao abrir uma rota administrativa.
  if (isAdminRoute || excludeCatalog) {
    return (
      <QueryClientProvider client={queryClient}>
        <div className="flex min-h-screen flex-col overflow-x-hidden">
          <main className="flex-1"><Outlet /></main>
        </div>
      </QueryClientProvider>
    );
  }

  return (
    <QueryClientProvider client={queryClient}>
      {/* Required: nested routes render here. Removing <Outlet /> breaks all child routes. */}
      <CartProvider>
        <RootCatalogProvider flag={ROOT_CATALOG_FLAG} pathname={pathname} data={loaderData} load={getCatalog}>
          <div className="flex min-h-screen flex-col overflow-x-hidden">
            <Header />
            <main className="flex-1"><Outlet /></main>
            <Footer />
          </div>
          <Toaster />
        </RootCatalogProvider>
      </CartProvider>
    </QueryClientProvider>
  );
}
