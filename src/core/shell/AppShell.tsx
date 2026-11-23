"use client";

import { useEffect, useMemo, useState, type FormEvent, type ReactNode } from "react";
import Image from "next/image";
import { usePathname, useRouter } from "next/navigation";
import { Menu, Search, X } from "lucide-react";
import { Button, Icon, Sidebar, type IconName } from "@/core/ui";
import { t } from "@/core/i18n";
import { mergeNavGroups } from "@/core/nav/merge";
import { moduleRegistries } from "@/modules/registry.generated";
import { Clock } from "./Clock";
import { RefreshButton } from "./RefreshButton";
import { UpdateBanner } from "./UpdateBanner";
import "./shell.css";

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
}: {
  children: ReactNode;
  labelVars?: Record<string, string>;
  account?: ReactNode;
  /** The person's own left menu colour (Ibrahim, 23 Nov; set on My profile). */
  railTone?: "dark" | "light";
}) {
  const router = useRouter();
  const pathname = usePathname();
  const [open, setOpen] = useState(false);
  const [query, setQuery] = useState("");

  const onSearch = (e: FormEvent) => {
    e.preventDefault();
    const href = searchHref(query);
    if (href) router.push(href);
  };

  const { groups, hrefById } = useMemo(() => {
    const hrefs = new Map<string, string>();
    const gs = mergeNavGroups(moduleRegistries.flatMap((r) => r.nav)).map((g) => ({
      id: g.id,
      label: t(g.labelKey, labelVars),
      items: g.items.map((i) => {
        hrefs.set(i.id, i.href);
        return {
          id: i.id,
          label: t(i.labelKey, labelVars),
          icon: <Icon name={i.icon as IconName} />,
        };
      }),
    }));
    return { groups: gs, hrefById: hrefs };
  }, [labelVars]);

  const activeId = useMemo(() => {
    let best: string | undefined;
    let bestLen = -1;
    hrefById.forEach((href, id) => {
      const match =
        href === "/" ? pathname === "/" : pathname === href || pathname.startsWith(`${href}/`);
      if (match && href.length > bestLen) {
        best = id;
        bestLen = href.length;
      }
    });
    return best;
  }, [pathname, hrefById]);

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
      <div className="app-rail" data-open={open ? "true" : "false"} data-tone={railTone}>
        <Sidebar
          product={{
            name: t("shell.product.name"),
            mark: <Image src="/brand/homedesk-mark.svg" alt="" width={28} height={28} />,
          }}
          groups={groups}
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
