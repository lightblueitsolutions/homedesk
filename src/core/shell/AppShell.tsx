"use client";

import {
  useEffect,
  useMemo,
  useState,
  useSyncExternalStore,
  useTransition,
  type FormEvent,
  type ReactNode,
} from "react";
import { BrandMark } from "@/core/ui/BrandMark";
import Link from "next/link";
import { usePathname, useRouter, useSearchParams } from "next/navigation";
import { Menu, Search, X } from "lucide-react";
import { Button, Icon } from "@/core/ui";
import { t } from "@/core/i18n";
import { isSettingsPath, railGroups, settingsItems, type MenuAccess } from "@/core/nav/visible";
import { withoutOffModules } from "@/core/nav/modules";
import { moduleRegistries } from "@/modules/registry.generated";
import { RegionalProvider } from "@/core/regional/RegionalProvider";
import type { RegionalSettings } from "@/core/regional/formats";
import { Clock } from "./Clock";
import { RailMenu } from "./RailMenu";
import { BackButton } from "./BackButton";
import { RefreshButton } from "./RefreshButton";
import { RailSignOut } from "./RailSignOut";
import { railIcon } from "./rail-icons";
import { UpdateBanner } from "./UpdateBanner";
import { mayLiftPageActions } from "./page-actions";
import { MotionLayer } from "@/core/ui/MotionLayer";
import "./shell.css";

const noSubscribe = () => () => {};

/** The single Settings button at the foot of the left menu; it opens the Settings page. */
const SETTINGS_ID = "settings-home";

const NO_MODULES_OFF: readonly string[] = [];

/** The menu row that the big "New first entry" button replaces. */
const NEW_ENTRY_ID = "jobs-new";

/** The menu row whose workspaces show as rows under it (Ibrahim, 3 Dec 2026). */
const WORKSPACE_HOME_ID = "jobs-home";

/** The id of the menu row for one workspace under Workspace home. */
export function workspaceRowId(workspaceId: string): string {
  return `${WORKSPACE_HOME_ID}:${workspaceId}`;
}

/**
 * Which workspace row is lit: only on the workspace home itself (/jobs), where the open workspace
 * is the one in the address, or the first one when the address names none or one not in the list.
 */
export function activeWorkspaceRow(
  pathname: string,
  w: string | null | undefined,
  workspaceIds: readonly string[],
): string | undefined {
  if (pathname !== "/jobs" || workspaceIds.length < 2) return undefined;
  const id = w && workspaceIds.includes(w) ? w : workspaceIds[0]!;
  return workspaceRowId(id);
}

/** What waits on a person, per menu row: a count, painted red when something needs them. */
export type RailCounts = Record<string, { count: number; alert?: boolean }>;

/** One workspace in the left menu, with its own pending-lead count when above zero. */
export interface MenuWorkspace {
  id: string;
  name: string;
  pending?: number;
}

const NO_WORKSPACES: readonly MenuWorkspace[] = [];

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
 * `labelVars` fills tenant words in menu labels, e.g. {plural} = "Clients" (supplied by the layout).
 */
export function AppShell({
  children,
  labelVars,
  account,
  quickEntry,
  railTone = "light",
  menuAccess = "all",
  modulesOff = NO_MODULES_OFF,
  railCounts,
  railUser,
  homeHref = "/",
  workspaces = NO_WORKSPACES,
  clockShowDate,
  clockSettings,
  branchPicker,
}: {
  children: ReactNode;
  labelVars?: Record<string, string>;
  account?: ReactNode;
  /**
   * The company's Quick Entry buttons this person may use (DL-5100). Shown in the top bar on
   * every page, before the clock.
   */
  quickEntry?: ReactNode;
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
  /**
   * The workspaces the person can open, in the company's order. With two or more, each is its own
   * row under Workspace home instead of a tab on the workspace home (Ibrahim, 3 Dec 2026).
   */
  workspaces?: readonly MenuWorkspace[];
  /** The company's "Show the date beside the clock" (standard 9.4). */
  clockShowDate?: boolean;
  /** The picked branch's own time zone and formats for the clock; left out, the company's. */
  clockSettings?: RegionalSettings | null;
  /** The top-bar branch picker (standard 6.1 section 9.2); it shows only with two or more. */
  branchPicker?: ReactNode;
}) {
  const router = useRouter();
  const pathname = usePathname();
  // False in the server's page, true once the app runs: lets the stylesheet keep the page's
  // buttons out of sight until they move up, so nothing jumps (PR 117 review S2).
  const running = useSyncExternalStore(
    noSubscribe,
    () => true,
    () => false,
  );
  const liftActions = mayLiftPageActions(pathname);
  const search = useSearchParams();
  const [open, setOpen] = useState(false);
  const [query, setQuery] = useState("");
  // The menu row that was clicked is lit until its page, or that page's loading screen, is there: on a
  // slow line that takes a trip (DL-5753).
  const [isMoving, startMoving] = useTransition();
  const [movingTo, setMovingTo] = useState<string>();

  const onSearch = (e: FormEvent) => {
    e.preventDefault();
    const href = searchHref(query);
    if (href) router.push(href);
  };

  const { groups, hrefById, navHref, settingsNav, canCreate } = useMemo(() => {
    const hrefs = new Map<string, string>();
    // Workspace rows go only where the menu sends a click, never into the "which row is lit"
    // matching: their addresses carry a query that would outscore /jobs/new and the job sheets.
    const extra = new Map<string, string>();
    const workspaceRows =
      workspaces.length > 1
        ? workspaces.map((w) => {
            const id = workspaceRowId(w.id);
            extra.set(id, `/jobs?w=${encodeURIComponent(w.id)}`);
            return {
              id,
              label: w.name,
              icon: null,
              count: w.pending,
              alert: (w.pending ?? 0) > 0,
            };
          })
        : undefined;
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
            children: i.id === WORKSPACE_HOME_ID ? workspaceRows : undefined,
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
      navHref: new Map([...hrefs, ...extra]),
      settingsNav: settingsItems(all, menuAccess),
      canCreate: built.some((g) => g.items.some((i) => i.id === NEW_ENTRY_ID)),
    };
  }, [labelVars, menuAccess, modulesOff, railCounts, workspaces]);

  const activeId = useMemo(() => {
    // Every settings screen lights up the one Settings button at the foot of the menu.
    if (isSettingsPath(pathname, settingsNav)) return SETTINGS_ID;
    const ws = activeWorkspaceRow(
      pathname,
      search?.get("w"),
      workspaces.map((w) => w.id),
    );
    return ws ?? activeMenuId(pathname, search, hrefById);
  }, [pathname, search, hrefById, settingsNav, workspaces]);

  useEffect(() => {
    if (!open) return;
    const onKey = (e: KeyboardEvent) => e.key === "Escape" && setOpen(false);
    document.addEventListener("keydown", onKey);
    return () => document.removeEventListener("keydown", onKey);
  }, [open]);

  return (
    <div className="app">
      <MotionLayer />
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
                <BrandMark size={26} />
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
                    router.push(navHref.get(NEW_ENTRY_ID) ?? "/jobs/new");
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
          picker={
            branchPicker ? <div className="app-branch-picker--rail">{branchPicker}</div> : undefined
          }
          search={
            <form className="app-search" role="search" onSubmit={onSearch}>
              <Search size={16} aria-hidden="true" className="app-search__icon" />
              <input
                data-unsaved="ignore"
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
          }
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
          signOut={<RailSignOut signInPath="/sign-in" />}
          activeId={activeId}
          movingId={isMoving ? movingTo : undefined}
          onAim={(id) => {
            const href = navHref.get(id);
            if (href) router.prefetch(href);
          }}
          onNavigate={(id) => {
            const href = navHref.get(id);
            setOpen(false);
            if (!href) return;
            setMovingTo(id);
            startMoving(() => router.push(href));
          }}
        />
      </div>
      {open ? (
        <div className="app-scrim" onClick={() => setOpen(false)} aria-hidden="true" />
      ) : null}
      <div className="app-main" data-running={running ? "true" : undefined}>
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
            {/* The open page's title and status line (DL-2011, LiftedPageHeader). */}
            <div id="app-topbar-title" className="app-topbar__title" />
          </div>
          {/* The open page's buttons and filters, from 1280px (DL-2012, LiftedPageHeader). Not
              on the protected screens, which keep their buttons in the page (page-actions.ts). */}
          {liftActions ? (
            <div
              id="app-topbar-actions"
              className="app-topbar__page-actions"
              role="group"
              aria-label={t("shell.topbar.pageActions")}
            />
          ) : null}
          {/* Quick Entry buttons (DL-5100): before the clock on wide screens; on a phone their own
              line under the bar, so the bar never grows wider than the screen. */}
          {quickEntry}
          <div className="app-topbar__end">
            {branchPicker ? <div className="app-branch-picker--bar">{branchPicker}</div> : null}
            {clockSettings ? (
              <RegionalProvider settings={clockSettings}>
                <Clock showDate={clockShowDate} />
              </RegionalProvider>
            ) : (
              <Clock showDate={clockShowDate} />
            )}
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
