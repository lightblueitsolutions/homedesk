"use client";

import { useEffect, useMemo, useState, type FormEvent, type ReactNode } from "react";
import Image from "next/image";
import Link from "next/link";
import { usePathname, useRouter, useSearchParams } from "next/navigation";
import { Menu, Search, X } from "lucide-react";
import { Button, Icon } from "@/core/ui";
import { t } from "@/core/i18n";
import { isSettingsPath, railGroups, settingsItems, type MenuAccess } from "@/core/nav/visible";
import { withoutOffModules } from "@/core/nav/modules";
import { moduleRegistries } from "@/modules/registry.generated";
import { Clock } from "./Clock";
import { RailMenu } from "./RailMenu";
import { BackButton } from "./BackButton";
import { RefreshButton } from "./RefreshButton";
import { railIcon } from "./rail-icons";
import { UpdateBanner } from "./UpdateBanner";
import "./shell.css";

/** The single Settings button at the foot of the left menu; it opens the Settings page. */
const SETTINGS_ID = "settings-home";

const NO_MODULES_OFF: readonly string[] = [];

/** The menu row that the big "New first entry" button replaces. */
const NEW_ENTRY_ID = "jobs-new";

/** What waits on a person, per menu row: a count, painted red when something needs them. */
export type RailCounts = Record<string, { count: number; alert?: boolean }>;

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

/** Up to two letters for the round badge by the person's name. */
export function initials(name: string): string {
  const parts = name.trim().split(/\s+/).filter(Boolean);
  return (
    parts.length > 1 ? parts[0]![0]! + parts[parts.length - 1]![0]! : (parts[0] ?? "").slice(0, 2)
  ).toUpperCase();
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
  railCounts,
  railUser,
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
  /** Counts shown on menu rows (pending leads, open complaints, ...). */
  railCounts?: RailCounts;
  /** The signed-in person, shown at the foot of the menu. */
  railUser?: { name: string; role: string };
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

  const { groups, hrefById, settingsNav, canCreate } = useMemo(() => {
    const hrefs = new Map<string, string>();
    const all = withoutOffModules(
      moduleRegistries.flatMap((r) => r.nav),
      modulesOff,
    );
    const built = railGroups(all, menuAccess);
    const gs = built
      .map((g) => ({
        id: g.id,
        label: t(g.labelKey, labelVars),
        items: g.items.map((i) => {
          hrefs.set(i.id, i.href);
          return {
            id: i.id,
            label: t(i.labelKey, labelVars),
            icon: railIcon(i.id, i.icon),
            count: railCounts?.[i.id]?.count,
            alert: railCounts?.[i.id]?.alert,
          };
        }),
      }))
      // The big button at the top takes the place of the "New entry" row.
      .map((g) => ({ ...g, items: g.items.filter((i) => i.id !== NEW_ENTRY_ID) }))
      .filter((g) => g.items.length > 0);
    hrefs.set(SETTINGS_ID, "/settings");
    return {
      groups: gs,
      hrefById: hrefs,
      settingsNav: settingsItems(all, menuAccess),
      canCreate: built.some((g) => g.items.some((i) => i.id === NEW_ENTRY_ID)),
    };
  }, [labelVars, menuAccess, modulesOff, railCounts]);

  const activeId = useMemo(() => {
    // Every settings screen lights up the one Settings button at the foot of the menu.
    if (isSettingsPath(pathname, settingsNav)) return SETTINGS_ID;
    return activeMenuId(pathname, search, hrefById);
  }, [pathname, search, hrefById, settingsNav]);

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
        className="app-rail app-rail--compact"
        data-open={open ? "true" : "false"}
        data-tone={railTone}
        onClick={(e) => {
          // The whole logo area (mark and name) opens the person's landing page.
          const target = e.target as HTMLElement;
          if (target.closest(".rail-menu__brand") && !target.closest("a")) {
            setOpen(false);
            router.push(homeHref);
          }
        }}
      >
        <RailMenu
          product={{
            name: t("shell.product.name"),
            mark: (
              <Link
                href={homeHref}
                aria-label={t("shell.topbar.logoHome")}
                onClick={() => setOpen(false)}
              >
                <Image src="/brand/homedesk-mark.svg" alt="" width={26} height={26} />
              </Link>
            ),
          }}
          groups={groups}
          create={
            canCreate
              ? {
                  label: t("shell.nav.newFirstEntry"),
                  onClick: () => {
                    setOpen(false);
                    router.push(hrefById.get(NEW_ENTRY_ID) ?? "/jobs/new");
                  },
                }
              : undefined
          }
          footer={[
            {
              id: SETTINGS_ID,
              label: t("shell.nav.settings"),
              icon: <Icon name="settings" size={16} />,
            },
          ]}
          user={
            railUser ? (
              <a className="rail-menu__me" href="/me">
                <span className="rail-menu__avatar" aria-hidden="true">
                  {initials(railUser.name)}
                </span>
                <span className="rail-menu__who">
                  <b>{railUser.name}</b>
                  <small>{railUser.role}</small>
                </span>
              </a>
            ) : undefined
          }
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
