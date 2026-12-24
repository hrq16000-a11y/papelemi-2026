import logoImg from "@/emp-orio/assets/papelemi-mark.svg";
import { useEffect, useState } from 'react';
import { useNavigate, Outlet, Link, useLocation } from 'react-router-dom';
import { useAuth } from '@/emp-orio/hooks/useAuth';
import { adminStoreAdapter } from '@/emp-orio/lib/adminStoreAdapter';
import { AdminStoreProvider, useAdminStore, type AdminStoreAdapter } from '@/emp-orio/contexts/AdminStoreContext';
import AdminStoreSwitcher from '@/emp-orio/components/admin/AdminStoreSwitcher';
import { Button } from '@/emp-orio/components/ui/button';
import { Collapsible, CollapsibleContent, CollapsibleTrigger } from '@/emp-orio/components/ui/collapsible';
import {
  LayoutDashboard, Package, Tags, Calendar, LogOut, Menu, Home, Sparkles,
  CreditCard, Archive, LayoutGrid, Globe, Gauge,
  ShoppingCart, Users, Settings, Search, HelpCircle, Rss, Instagram, MapPin,
  Image, MessageSquare, Tag, ArrowRightLeft, BarChart3, ShieldCheck, Bot,
  Activity, Clock, Star, BookOpen, TrendingUp, Network, Rocket, BrainCircuit,
  Brain, Landmark, Cpu, Orbit, Eye, Compass, Crown, Infinity as InfinityIcon,
  Hexagon, Layers3, ShieldAlert, Boxes, ChevronDown, Cookie, Truck, Power, BellRing,
} from 'lucide-react-v462';
import { cn } from '@/emp-orio/lib/utils';
import { EXECUTIVE_NAV, type NavGroup, type NavLeaf } from '@/emp-orio/lib/executiveNavigation';
import { useAdminPageTracking } from '@/emp-orio/hooks/useAdminPageTracking';
import { trackAdminEvent } from '@/emp-orio/lib/adminUsage';
import AdminSearchBar from '@/emp-orio/components/admin/AdminSearchBar';
import DraftNavigationGuard from '@/emp-orio/components/admin/DraftNavigationGuard';
import BackToHomeSections from '@/emp-orio/components/admin/BackToHomeSections';
import AdminCommandPalette from '@/emp-orio/components/admin/AdminCommandPalette';
import AdminMotionPreference from '@/emp-orio/components/admin/AdminMotionPreference';
import {
  Breadcrumb,
  BreadcrumbItem,
  BreadcrumbLink,
  BreadcrumbList,
  BreadcrumbPage,
  BreadcrumbSeparator,
} from '@/emp-orio/components/ui/breadcrumb';
import {
  Sheet,
  SheetContent,
  SheetDescription,
  SheetTitle,
  SheetTrigger,
} from '@/emp-orio/components/ui/sheet';

const ICONS: Record<string, React.ComponentType<{ className?: string }>> = {
  LayoutDashboard, Package, Tags, Calendar, Home, Sparkles, CreditCard, Archive,
  LayoutGrid, Globe, Gauge, ShoppingCart, Users, Settings, Search, HelpCircle,
  Rss, Instagram, MapPin, Image, MessageSquare,
  Tag, ArrowRightLeft, BarChart3, ShieldCheck, Bot, Activity, Clock, Star,
  BookOpen, TrendingUp, Network, Rocket, BrainCircuit, Brain, Landmark, Cpu,
  Orbit, Eye, Compass, Crown, Infinity: InfinityIcon, Hexagon, Layers3,
  ShieldAlert, Boxes, Menu, Cookie, Truck, Power, BellRing,
};

function isNavPathActive(pathname: string, targetPath: string) {
  const currentPath = pathname.replace(/\/+$/, '') || '/';
  return currentPath === targetPath ||
    (targetPath !== '/admin' && currentPath.startsWith(targetPath + '/'));
}

function getAdminPageLabel(pathname: string) {
  const currentPath = pathname.replace(/\/+$/, '') || '/admin';
  const matchingItem = EXECUTIVE_NAV
    .flatMap((group) => group.items)
    .filter((item) => isNavPathActive(currentPath, item.path))
    .sort((a, b) => b.path.length - a.path.length)[0];

  if (matchingItem) return matchingItem.label;
  if (currentPath === '/admin') return 'Dashboard';

  return currentPath
    .split('/')
    .filter(Boolean)
    .slice(1)
    .map((segment) => decodeURIComponent(segment).replace(/[-_]/g, ' '))
    .join(' / ');
}

function NavItem({ leaf, active, onClick }: { leaf: NavLeaf; active: boolean; onClick: () => void }) {
  const Icon = ICONS[leaf.icon] ?? Sparkles;
  return (
    <Link
      to={leaf.path}
      onClick={() => {
        trackAdminEvent('nav_click', leaf.label || leaf.path);
        onClick();
      }}
      aria-current={active ? 'page' : undefined}
      className={cn(
        "flex items-center gap-2.5 rounded-lg px-3 py-2 text-sm transition-colors focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring focus-visible:ring-offset-2",
        active
          ? "bg-primary text-primary-foreground shadow-sm"
          : "text-muted-foreground hover:bg-muted hover:text-foreground"
      )}
    >
      <Icon className="h-4 w-4 shrink-0" aria-hidden="true" />
      <span className="truncate">{leaf.label}</span>
    </Link>
  );
}

function NavGroupSection({ group, pathname, onItemClick, forceOpen }: { group: NavGroup; pathname: string; onItemClick: () => void; forceOpen?: boolean }) {
  const containsActive = group.items.some((item) => isNavPathActive(pathname, item.path));
  const [open, setOpen] = useState<boolean>(group.defaultOpen || containsActive);

  useEffect(() => {
    if (forceOpen || containsActive) setOpen(true);
  }, [forceOpen, containsActive, pathname]);

  if (!group.collapsible) {
    return (
      <div className="space-y-0.5">
        <div className="px-3 py-1.5 text-[10px] font-semibold uppercase tracking-wider text-muted-foreground/70">
          {group.label}
        </div>
        {group.items.map((leaf) => (
          <NavItem key={leaf.path} leaf={leaf} active={isNavPathActive(pathname, leaf.path)} onClick={onItemClick} />
        ))}
      </div>
    );
  }

  return (
    <Collapsible open={open} onOpenChange={setOpen}>
      <CollapsibleTrigger className="flex w-full items-center justify-between rounded-lg px-3 py-1.5 text-left text-[10px] font-semibold uppercase tracking-wider text-muted-foreground/70 transition-colors hover:bg-muted/60 hover:text-foreground focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring focus-visible:ring-offset-2">
        <span className="flex items-center gap-1.5">
          {group.label}
          {group.hiddenByDefault && (
            <span className="text-[9px] font-normal normal-case text-muted-foreground/60">(avançado)</span>
          )}
        </span>
        <ChevronDown className={cn("h-3.5 w-3.5 transition-transform", open && "rotate-180")} aria-hidden="true" />
      </CollapsibleTrigger>
      <CollapsibleContent className="mt-0.5 space-y-0.5">
        {group.items.map((leaf) => (
          <NavItem key={leaf.path} leaf={leaf} active={isNavPathActive(pathname, leaf.path)} onClick={onItemClick} />
        ))}
      </CollapsibleContent>
    </Collapsible>
  );
}

interface AdminSidebarContentProps {
  pathname: string;
  advanced: boolean;
  onToggleAdvanced: () => void;
  onNavigate: () => void;
  onSignOut: () => void;
  userEmail?: string | null;
  mobile?: boolean;
}

function AdminSidebarContent({
  pathname,
  advanced,
  onToggleAdvanced,
  onNavigate,
  onSignOut,
  userEmail,
  mobile = false,
}: AdminSidebarContentProps) {
  return (
    <>
      <div className={cn(
        "flex shrink-0 items-center justify-between border-b border-border/50 p-4",
        mobile && "pr-14"
      )}>
        <Link to="/admin" onClick={onNavigate} className="group flex min-w-0 items-center gap-2.5">
          <span className="flex h-11 w-11 shrink-0 items-center justify-center overflow-hidden rounded-full bg-white shadow ring-2 ring-primary/20 transition-colors group-hover:ring-primary/40">
            <img src={logoImg} alt="PapeLemi" className="h-full w-full object-contain p-1" />
          </span>
          <span className="min-w-0">
            <span className="block truncate font-display text-base leading-tight text-foreground">PapeLemi</span>
            <span className="text-[10px] text-muted-foreground">Painel administrativo</span>
          </span>
        </Link>
      </div>

      <div className="shrink-0 px-2.5 pb-1 pt-2.5">
        <AdminSearchBar onResultSelect={onNavigate} />
      </div>

      <div className="shrink-0 px-2.5 pb-1 pt-2">
        <button
          type="button"
          onClick={onToggleAdvanced}
          className={cn(
            "flex min-h-10 w-full items-center justify-between gap-2 rounded-lg border px-3 py-2 text-xs font-medium transition-colors focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring focus-visible:ring-offset-2",
            advanced
              ? "border-primary/30 bg-primary/10 text-primary hover:bg-primary/15"
              : "border-border/60 bg-muted/40 text-muted-foreground hover:bg-muted"
          )}
          aria-pressed={advanced}
          title="Expande os grupos e revela módulos avançados"
        >
          <span className="flex items-center gap-2">
            <Layers3 className="h-3.5 w-3.5" aria-hidden="true" />
            Modo avançado
          </span>
          <span className={cn(
            "rounded px-1.5 py-0.5 text-[10px] uppercase tracking-wider",
            advanced ? "bg-primary text-primary-foreground" : "bg-muted-foreground/20 text-muted-foreground"
          )}>
            {advanced ? "on" : "off"}
          </span>
        </button>
      </div>

      <nav
        id={mobile ? "admin-nav-scroller-mobile" : "admin-nav-scroller"}
        aria-label="Navegação administrativa"
        className="scrollbar-thin scrollbar-thumb-border min-h-0 flex-1 space-y-2 overflow-y-auto overscroll-contain p-2.5 [scrollbar-gutter:stable]"
      >
        {EXECUTIVE_NAV
          .filter((group) => advanced || !group.hiddenByDefault)
          .map((group) => (
            <NavGroupSection
              key={group.id}
              group={group}
              pathname={pathname}
              onItemClick={onNavigate}
              forceOpen={advanced}
            />
          ))}
      </nav>

      <div className="shrink-0 space-y-1.5 border-t border-border/50 bg-card/80 p-3 backdrop-blur-sm">
        <div className="flex min-w-0 items-center justify-between gap-2 px-2 py-1">
          <span className="min-w-0 truncate text-xs text-muted-foreground" title={userEmail ?? 'Conta administrativa'}>
            {userEmail ?? 'Conta administrativa'}
          </span>
          <span className="shrink-0 rounded-full bg-primary/10 px-2 py-0.5 text-[10px] font-medium text-primary">
            Admin
          </span>
        </div>
        <div className="flex items-center gap-1.5">
          <Link
            to="/"
            onClick={onNavigate}
            className="flex min-h-10 flex-1 items-center gap-2.5 rounded-lg px-3 py-2 text-sm text-muted-foreground transition-colors hover:bg-accent hover:text-foreground focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring focus-visible:ring-offset-2"
          >
            <Home className="h-4 w-4" aria-hidden="true" />
            <span>Ver site</span>
          </Link>
          <Link
            to="/admin/fretes"
            title="Gestão de Fretes"
            aria-label="Ir para Gestão de Fretes"
            onClick={() => {
              trackAdminEvent('nav_click', 'shortcut_shipping');
              onNavigate();
            }}
            className="rounded-lg p-2.5 text-muted-foreground transition-colors hover:bg-accent hover:text-foreground focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring focus-visible:ring-offset-2"
          >
            <Truck className="h-4 w-4" aria-hidden="true" />
          </Link>
        </div>
        <Button
          type="button"
          variant="ghost"
          className="h-10 w-full justify-start gap-2.5 rounded-lg py-2 text-sm text-destructive hover:bg-destructive/10 hover:text-destructive focus-visible:ring-2 focus-visible:ring-ring focus-visible:ring-offset-2"
          onClick={onSignOut}
          aria-label="Sair do painel administrativo"
        >
          <LogOut className="h-4 w-4" aria-hidden="true" />
          <span>Sair</span>
        </Button>
      </div>
    </>
  );
}

type AdminLayoutAuth = ReturnType<typeof useAuth>;

const AdminLayoutShell = ({ auth }: { auth: AdminLayoutAuth }) => {
  const navigate = useNavigate();
  const location = useLocation();
  const { user, isAdmin, loading, signOut } = auth;
  const { clearStoreContext } = useAdminStore();
  const [sidebarOpen, setSidebarOpen] = useState(false);
  const [advanced, setAdvanced] = useState<boolean>(() => {
    try { return localStorage.getItem('admin_advanced_mode') === '1'; } catch { return false; }
  });

  // Preserve navigation scroll when switching the advanced menu.
  const toggleAdvanced = () => {
    const mobileNav = document.getElementById('admin-nav-scroller-mobile');
    const desktopNav = document.getElementById('admin-nav-scroller');
    const nav = mobileNav?.getClientRects().length ? mobileNav : desktopNav;
    const previousScrollTop = nav?.scrollTop ?? 0;

    setAdvanced((value) => {
      const next = !value;
      try { localStorage.setItem('admin_advanced_mode', next ? '1' : '0'); } catch { /* noop */ }
      requestAnimationFrame(() => {
        const nextMobileNav = document.getElementById('admin-nav-scroller-mobile');
        const nextDesktopNav = document.getElementById('admin-nav-scroller');
        const nextNav = nextMobileNav?.getClientRects().length ? nextMobileNav : nextDesktopNav;
        if (nextNav) nextNav.scrollTop = previousScrollTop;
      });
      return next;
    });
  };

  useAdminPageTracking();

  useEffect(() => {
    if (!loading && (!user || !isAdmin)) {
      navigate('/admin/login');
    }
  }, [user, isAdmin, loading, navigate]);

  useEffect(() => {
    setSidebarOpen(false);
  }, [location.pathname]);

  const handleSignOut = async () => {
    await clearStoreContext();
    await signOut();
    navigate('/admin/login');
  };

  if (loading) {
    return (
      <div className="flex min-h-screen items-center justify-center bg-gradient-to-br from-primary/5 via-background to-accent/10">
        <div className="flex flex-col items-center gap-4">
          <div className="relative">
            <div className="h-16 w-16 animate-spin rounded-full border-4 border-primary/20 border-t-primary" />
            <Sparkles className="absolute left-1/2 top-1/2 h-6 w-6 -translate-x-1/2 -translate-y-1/2 text-primary" />
          </div>
          <p className="font-medium text-muted-foreground">Carregando...</p>
        </div>
      </div>
    );
  }

  if (!user || !isAdmin) return null;

  const closeMobile = () => setSidebarOpen(false);
  const currentPageLabel = getAdminPageLabel(location.pathname);
  const isDashboard = location.pathname.replace(/\/+$/, '') === '/admin';

  return (
    <Sheet open={sidebarOpen} onOpenChange={setSidebarOpen}>
      <div className="flex h-dvh min-h-0 overflow-hidden bg-gradient-to-br from-muted/30 via-background to-accent/5">
        <aside className="fixed inset-y-0 left-0 z-40 hidden h-dvh w-64 flex-col border-r border-border/50 bg-card/95 shadow-xl backdrop-blur-xl lg:flex lg:shadow-none">
          <AdminSidebarContent
            pathname={location.pathname}
            advanced={advanced}
            onToggleAdvanced={toggleAdvanced}
            onNavigate={closeMobile}
            onSignOut={handleSignOut}
            userEmail={user.email}
          />
        </aside>

        <SheetContent
          side="left"
          className="flex h-dvh w-64 max-w-[calc(100vw-1rem)] flex-col gap-0 overflow-hidden border-r border-border/50 bg-card/95 p-0 shadow-xl backdrop-blur-xl"
        >
          <SheetTitle className="sr-only">Navegação administrativa PapeLemi</SheetTitle>
          <SheetDescription className="sr-only">Menu principal do painel administrativo.</SheetDescription>
          <AdminSidebarContent
            pathname={location.pathname}
            advanced={advanced}
            onToggleAdvanced={toggleAdvanced}
            onNavigate={closeMobile}
            onSignOut={handleSignOut}
            userEmail={user.email}
            mobile
          />
        </SheetContent>

        <div className="flex min-h-0 min-w-0 flex-1 flex-col overflow-hidden lg:ml-64">
          <header className="flex h-16 shrink-0 items-center justify-between border-b border-border/50 bg-card/90 px-4 shadow-sm backdrop-blur-xl lg:hidden">
            <SheetTrigger asChild>
              <button
                type="button"
                className="rounded-xl p-2.5 text-foreground transition-colors hover:bg-primary/10 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring focus-visible:ring-offset-2"
                aria-label="Abrir menu de navegação"
                title="Abrir menu"
              >
                <Menu className="h-5 w-5" aria-hidden="true" />
              </button>
            </SheetTrigger>
            <Link to="/admin" className="flex min-w-0 items-center gap-2" aria-label="PapeLemi — Painel administrativo">
              <span className="flex h-9 w-9 shrink-0 items-center justify-center overflow-hidden rounded-full bg-white shadow ring-1 ring-primary/20">
                <img src={logoImg} alt="" className="h-full w-full object-contain p-0.5" />
              </span>
              <span className="truncate font-display text-base text-foreground">PapeLemi</span>
            </Link>
            <span className="w-10" aria-hidden="true" />
          </header>

          <main
            id="admin-main-content"
            aria-label="Conteúdo administrativo"
            className="flex min-h-0 min-w-0 flex-1 flex-col overflow-x-hidden overflow-y-auto overscroll-contain"
            tabIndex={-1}
          >
            <div className="flex min-w-0 flex-wrap items-center justify-between gap-3 border-b border-border/60 bg-card/50 px-4 py-3 sm:px-6 lg:px-8">
              <Breadcrumb className="min-w-0">
                <BreadcrumbList className="min-w-0">
                  {isDashboard ? (
                    <BreadcrumbItem>
                      <BreadcrumbPage>Dashboard</BreadcrumbPage>
                    </BreadcrumbItem>
                  ) : (
                    <>
                      <BreadcrumbItem>
                        <BreadcrumbLink asChild>
                          <Link to="/admin">Dashboard</Link>
                        </BreadcrumbLink>
                      </BreadcrumbItem>
                      <BreadcrumbSeparator />
                      <BreadcrumbItem className="min-w-0">
                        <BreadcrumbPage className="max-w-[58vw] truncate sm:max-w-[28rem]">
                          {currentPageLabel}
                        </BreadcrumbPage>
                      </BreadcrumbItem>
                    </>
                  )}
                </BreadcrumbList>
              </Breadcrumb>
              <div className="flex min-w-0 items-center gap-2">
                <AdminStoreSwitcher />
                <AdminMotionPreference userId={user.id} />
              </div>
            </div>
            <BackToHomeSections />
            <Outlet />
          </main>
        </div>

        <DraftNavigationGuard />
        <AdminCommandPalette />
      </div>
    </Sheet>
  );
};

const AdminLayout = ({ storeAdapter }: { storeAdapter?: AdminStoreAdapter } = {}) => {
  const auth = useAuth();
  return (
    <AdminStoreProvider userId={auth.user?.id ?? null} adapter={storeAdapter ?? adminStoreAdapter}>
      <AdminLayoutShell auth={auth} />
    </AdminStoreProvider>
  );
};

export default AdminLayout;
