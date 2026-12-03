"use client";

import { useEffect, useMemo, useState, type FormEvent, type ReactNode } from "react";
import Image from "next/image";
import Link from "next/link";
import { usePathname, useRouter, useSearchParams } from "next/navigation";
import { Menu, Search, X } from "lucide-react";
import { Button, Icon, Sidebar } from "@/core/ui";
import { t } from "@/core/i18n";
import { isSettingsPath, railGroups, settingsItems, type MenuAccess } from "@/core/nav/visible";
import { withoutOffModules } from "@/core/nav/modules";
import { moduleRegistries } from "@/modules/registry.generated";
import { Clock } from "./Clock";
import { BackButton } from "./BackButton";
import { RefreshButton } from "./RefreshButton";
import { railIcon } from "./rail-icons";
import { UpdateBanner } from "./UpdateBanner";
import "./shell.css";

/** The single Settings button at the foot of the left menu; it opens the Settings page. */
const SETTINGS_ID = "settings-home";

const NO_MODULES_OFF: readonly string[] = [];

/** A long menu (an owner sees about 20 rows) gets a "filter" box at its top. */
const RAIL_FILTER_FROM = 12;

/**
 * The menu row for the page open now: the longest matching address wins, so /jobs/new lights
 * "New entry", not "Workspace home". A row whose address carries a query (Settle incentives is
 * /earnings/lines?settle) matches only when the page has that query too.
 */
export function activeMenuId(
  pathname: string,
  search: { has(key: string): boolean } | null,
  hrefById: Map<string, string>,
): string | undefined {
  let best: string | undefined;
  let bestLen = -1;
  hrefById.forEach((full, id) => {
    const [href, query] = full.split("?") as [string, string | undefined];
    const keys = query ? [...new URLSearchParams(query).keys()] : [];
    if (keys.some((k) => !search?.has(k))) return;
    const match =
      href === "/" ? pathname === "/" : pathname === href || pathname.startsWith(`${href}/`);
    if (match && full.length > bestLen) {
      best = id;
      bestLen = full.length;
    }
  });
  return best;
}

/** Where the top bar's search box sends the person: the global search page. */
export function searchHref(query: string): string | null {
  const q = query.trim().slice(0, 100);
  return q ? `/search?q=${encodeURIComponent(q)}` : null;
}

/**
 * The staff screens: left menu, top bar with search, live clock, refresh and the update banner.
 * `labelVars` fills tenant words in menu labels, e.g. {plural} = "Patients" (supplied by the layout).
 */
export function AppShell({
  children,
  labelVars,
  account,
  railTone = "dark",
  menuAccess = "all",
  modulesOff = NO_MODULES_OFF,
  homeHref = "/",
}: {
  children: ReactNode;
  labelVars?: Record<string, string>;
  account?: ReactNode;
  /** The person's own left menu colour (Ibrahim, 23 Nov; set on My profile). */
  railTone?: "dark" | "light";
  /** What the person may open: the menu hides the rest (the server still checks every page). */
  menuAccess?: MenuAccess;
  /** Modules that are off in the company's plan: their rows are hidden (Phase 4 section 6.4). */
  modulesOff?: readonly string[];
  /** The person's own landing page: where the logo and a Back with no history go. */
  homeHref?: string;
}) {
  const router = useRouter();
  const pathname = usePathname();
  const search = useSearchParams();
  const [open, setOpen] = useState(false);
  const [query, setQuery] = useState("");

  const onSearch = (e: FormEvent) => {
    e.preventDefault();
    const href = searchHref(query);
    if (href) router.push(href);
  };

  const { groups, hrefById, settingsNav } = useMemo(() => {
    const hrefs = new Map<string, string>();
    const all = withoutOffModules(
      moduleRegistries.flatMap((r) => r.nav),
      modulesOff,
    );
    const gs = railGroups(all, menuAccess).map((g) => ({
      id: g.id,
      label: t(g.labelKey, labelVars),
      items: g.items.map((i) => {
        hrefs.set(i.id, i.href);
        return {
          id: i.id,
          label: t(i.labelKey, labelVars),
          icon: railIcon(i.id, i.icon),
        };
      }),
    }));
    hrefs.set(SETTINGS_ID, "/settings");
    return { groups: gs, hrefById: hrefs, settingsNav: settingsItems(all, menuAccess) };
  }, [labelVars, menuAccess, modulesOff]);

  const activeId = useMemo(() => {
    // Every settings screen lights up the one Settings button at the foot of the menu.
    if (isSettingsPath(pathname, settingsNav)) return SETTINGS_ID;
    return activeMenuId(pathname, search, hrefById);
  }, [pathname, search, hrefById, settingsNav]);

  const itemCount = groups.reduce((n, g) => n + g.items.length, 0);

  useEffect(() => {
    if (!open) return;
    const onKey = (e: KeyboardEvent) => e.key === "Escape" && setOpen(false);
    document.addEventListener("keydown", onKey);
    return () => document.removeEventListener("keydown", onKey);
  }, [open]);

  return (
    <div className="app">
      <a className="app-skip" href="#main">
        {t("shell.nav.skipToContent")}
      </a>
      <div
        className="app-rail"
        data-open={open ? "true" : "false"}
        data-tone={railTone}
        onClick={(e) => {
          // The whole logo area (mark and name) opens the person's landing page.
          const target = e.target as HTMLElement;
          if (target.closest(".hd-rail__brand") && !target.closest("a")) {
            setOpen(false);
            router.push(homeHref);
          }
        }}
      >
        <Sidebar
          product={{
            name: t("shell.product.name"),
            mark: (
              <Link
                href={homeHref}
                aria-label={t("shell.topbar.logoHome")}
                onClick={() => setOpen(false)}
              >
                <Image src="/brand/homedesk-mark.svg" alt="" width={28} height={28} />
              </Link>
            ),
          }}
          groups={groups}
          searchable={itemCount > RAIL_FILTER_FROM}
          footerItems={[
            { id: SETTINGS_ID, label: t("shell.nav.settings"), icon: <Icon name="settings" /> },
          ]}
          activeId={activeId}
          onNavigate={(id) => {
            const href = hrefById.get(id);
            setOpen(false);
            if (href) router.push(href);
          }}
        />
      </div>
      {open ? (
        <div className="app-scrim" onClick={() => setOpen(false)} aria-hidden="true" />
      ) : null}
      <div className="app-main">
        <UpdateBanner />
        <header className="app-topbar">
          <div className="app-topbar__start">
            <span className="app-topbar__menu">
              <Button
                variant="ghost"
                title={open ? t("shell.nav.closeMenu") : t("shell.nav.menu")}
                icon={open ? <X size={18} /> : <Menu size={18} />}
                onClick={() => setOpen((v) => !v)}
              />
            </span>
            <form className="app-search" role="search" onSubmit={onSearch}>
              <Search size={16} aria-hidden="true" className="app-search__icon" />
              <input
                className="app-search__input"
                type="search"
                name="q"
                value={query}
                maxLength={100}
                onChange={(e) => setQuery(e.target.value)}
                placeholder={t("shell.topbar.searchPlaceholder")}
                aria-label={t("shell.topbar.search")}
              />
            </form>
          </div>
          <div className="app-topbar__end">
            <Clock />
            <BackButton fallbackHref={homeHref} />
            <RefreshButton />
            {account}
          </div>
        </header>
        <main id="main" className="app-content">
          {children}
        </main>
      </div>
    </div>
  );
}
