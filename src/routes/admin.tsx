import { createFileRoute } from "@tanstack/react-router";
import { lazy, Suspense, useEffect, useState } from "react";
import "@/emp-orio/admin-theme.css";

const EmporioAdminApp = lazy(() => import("@/emp-orio/EmporioAdminApp"));

function AdminLoading() {
  return (
    <div className="min-h-screen bg-background flex items-center justify-center p-4" role="status" aria-busy="true">
      <p className="text-sm text-muted-foreground">Carregando painel administrativo…</p>
    </div>
  );
}

function AdminClientOnly() {
  const [ready, setReady] = useState(false);
  useEffect(() => { setReady(true); }, []);
  return ready ? <Suspense fallback={<AdminLoading />}><EmporioAdminApp /></Suspense> : <AdminLoading />;
}

export const Route = createFileRoute("/admin")({
  head: () => ({ meta: [{ title: "Painel administrativo — PapeLemi" }, { name: "description", content: "Gestão operacional da PapeLemi." }, { name: "robots", content: "noindex, nofollow" }] }),
  component: () => <div className="emp-orio-admin"><AdminClientOnly /></div>,
});