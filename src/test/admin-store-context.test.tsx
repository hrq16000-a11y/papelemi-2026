import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import {
  AdminStoreProvider,
  createAdminStoreRef,
  useAdminStore,
  type AdminStoreAdapter,
  type AdminStoreOption,
  type AdminStoreSnapshot,
} from "@/emp-orio/contexts/AdminStoreContext";

const papeLemi: AdminStoreOption = {
  ref: createAdminStoreRef("00000000-0000-4000-8000-000000000001"),
  name: "PapeLemi",
  logoUrl: null,
  permissions: { products: true, orders: true },
};

const emporio: AdminStoreOption = {
  ref: createAdminStoreRef("00000000-0000-4000-8000-000000000002"),
  name: "Empório Lele Cute",
  logoUrl: null,
  permissions: { products: true, orders: false },
};

function snapshot(activeStore: AdminStoreOption | null): AdminStoreSnapshot {
  return { stores: [papeLemi, emporio], activeStore };
}

function Probe() {
  const {
    status,
    currentStoreName,
    error,
    switchStore,
    clearStoreContext,
  } = useAdminStore();

  return (
    <div>
      <output data-testid="status">{status}</output>
      <output data-testid="active">{currentStoreName ?? "nenhuma"}</output>
      <output data-testid="error">{error ?? ""}</output>
      <button type="button" onClick={() => void switchStore(emporio.ref)}>
        alternar
      </button>
      <button type="button" onClick={clearStoreContext}>
        limpar
      </button>
    </div>
  );
}

function renderProvider(adapter?: AdminStoreAdapter, userId: string | null = "user-1") {
  const queryClient = new QueryClient({
    defaultOptions: { queries: { retry: false }, mutations: { retry: false } },
  });

  const view = render(
    <QueryClientProvider client={queryClient}>
      <AdminStoreProvider userId={userId} adapter={adapter}>
        <Probe />
      </AdminStoreProvider>
    </QueryClientProvider>,
  );

  return { queryClient, ...view };
}

beforeEach(() => {
  sessionStorage.clear();
});

afterEach(() => {
  cleanup();
});

describe("AdminStoreContext — R14.1 frontend", () => {
  it("permanece indisponível sem adaptador e não inventa uma loja ativa", () => {
    renderProvider();

    expect(screen.getByTestId("status")).toHaveTextContent("unavailable");
    expect(screen.getByTestId("active")).toHaveTextContent("nenhuma");
  });

  it("envia a preferência local como dica e usa somente a loja confirmada pelo adaptador", async () => {
    sessionStorage.setItem(
      "papelemi:admin:preferred-store:v1:user-1",
      emporio.ref,
    );
    const loadContext = vi.fn(
      async (input: { preferredStoreRef?: typeof emporio.ref }) => {
        expect(input.preferredStoreRef).toBe(emporio.ref);
        return snapshot(emporio);
      },
    );
    const adapter: AdminStoreAdapter = {
      loadContext,
      switchStore: vi.fn(async () => snapshot(emporio)),
    };

    renderProvider(adapter);

    await waitFor(() => {
      expect(screen.getByTestId("active")).toHaveTextContent("Empório Lele Cute");
    });
    expect(loadContext).toHaveBeenCalledTimes(1);
  });

  it("troca somente após confirmação e limpa o namespace de cache administrativo", async () => {
    const adapter: AdminStoreAdapter = {
      loadContext: vi.fn(async () => snapshot(papeLemi)),
      switchStore: vi.fn(async () => snapshot(emporio)),
    };
    const { queryClient } = renderProvider(adapter);

    queryClient.setQueryData(["admin", "store", papeLemi.ref, "products"], ["dado-antigo"]);

    await waitFor(() => {
      expect(screen.getByTestId("active")).toHaveTextContent("PapeLemi");
    });
    fireEvent.click(screen.getByRole("button", { name: "alternar" }));

    await waitFor(() => {
      expect(screen.getByTestId("active")).toHaveTextContent("Empório Lele Cute");
    });
    expect(queryClient.getQueryData(["admin", "store", papeLemi.ref, "products"])).toBeUndefined();
    expect(
      sessionStorage.getItem("papelemi:admin:preferred-store:v1:user-1"),
    ).toBe(emporio.ref);
  });

  it("mantém a loja anterior quando o adaptador rejeita a troca", async () => {
    const adapter: AdminStoreAdapter = {
      loadContext: vi.fn(async () => snapshot(papeLemi)),
      switchStore: vi.fn(async () => {
        throw new Error("detalhe interno não deve ser exibido");
      }),
    };

    renderProvider(adapter);

    await waitFor(() => {
      expect(screen.getByTestId("active")).toHaveTextContent("PapeLemi");
    });
    fireEvent.click(screen.getByRole("button", { name: "alternar" }));

    await waitFor(() => {
      expect(screen.getByTestId("status")).toHaveTextContent("ready");
      expect(screen.getByTestId("active")).toHaveTextContent("PapeLemi");
      expect(screen.getByTestId("error")).toHaveTextContent(
        "Não foi possível alternar de loja. A loja atual foi mantida.",
      );
    });
  });

  it("rejeita uma loja ativa que não pertence à lista autorizada", async () => {
    const invalidSnapshot = {
      stores: [papeLemi],
      activeStore: emporio,
    } as AdminStoreSnapshot;
    const adapter: AdminStoreAdapter = {
      loadContext: vi.fn(async () => invalidSnapshot),
      switchStore: vi.fn(async () => invalidSnapshot),
    };

    renderProvider(adapter);

    await waitFor(() => {
      expect(screen.getByTestId("status")).toHaveTextContent("error");
      expect(screen.getByTestId("active")).toHaveTextContent("nenhuma");
    });
  });

  it("limpa preferência e contexto no logout", async () => {
    const adapter: AdminStoreAdapter = {
      loadContext: vi.fn(async () => snapshot(papeLemi)),
      switchStore: vi.fn(async () => snapshot(emporio)),
    };
    renderProvider(adapter);
    await waitFor(() => {
      expect(screen.getByTestId("active")).toHaveTextContent("PapeLemi");
    });

    fireEvent.click(screen.getByRole("button", { name: "limpar" }));

    expect(screen.getByTestId("status")).toHaveTextContent("unavailable");
    expect(screen.getByTestId("active")).toHaveTextContent("nenhuma");
    expect(
      sessionStorage.getItem("papelemi:admin:preferred-store:v1:user-1"),
    ).toBeNull();
  });
});
