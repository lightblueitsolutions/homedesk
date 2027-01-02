"use client";

import Link from "next/link";
import { usePathname, useRouter } from "next/navigation";
import { useMemo, useState, type ReactNode } from "react";
import {
  Building2,
  ChevronDown,
  Columns3,
  Languages,
  List,
  Search,
  ShieldCheck,
  SlidersHorizontal,
  Truck,
  UserRound,
  Users,
  Wallet,
  type LucideIcon,
} from "lucide-react";
import { t, usesWords } from "@/core/i18n";
import type { SettingsIcon } from "@/core/nav/settings-screens";
import type { SettingsTreeHead } from "@/core/nav/visible";
import "./settings-frame.css";

// The server picks the screens and hands over the key of each name.
usesWords("settings.screens6.names");

const ICONS: Record<SettingsIcon, LucideIcon> = {
  building: Building2,
  users: Users,
  languages: Languages,
  list: List,
  columns: Columns3,
  truck: Truck,
  wallet: Wallet,
  "user-round": UserRound,
  sliders: SlidersHorizontal,
  shield: ShieldCheck,
};

/** True when the path is this screen's address or one of its own pages (a record inside it). */
function isOn(pathname: string, href: string): boolean {
  const base = href.split("?")[0]!;
  return pathname === base || pathname.startsWith(`${base}/`);
}

/** The menu item the person is on: the longest address that matches (so /staff/roles is Roles). */
function activeId(pathname: string, tree: SettingsTreeHead[]): string | null {
  let best: { id: string; len: number } | null = null;
  for (const h of tree)
    for (const g of h.groups)
      for (const i of g.items) {
        const base = i.href.split("?")[0]!;
        if (isOn(pathname, i.href) && (!best || base.length > best.len))
          best = { id: i.id, len: base.length };
      }
  return best?.id ?? null;
}

/**
 * Settings frame (standard 6.1 §8, QuDesk's layout as Ibrahim asked): the Settings menu on the
 * left and the open screen on the right. The menu has a search box, then the three headings
 * (Master Settings, Rule Settings, Audit Trail); under each, groups with an icon that open and
 * close (§8.4) and list their screens along a tree line. Only screens the person may open are
 * passed in, so empty groups and headings never show. Below 1100px one grouped picker sits above
 * the screen instead, so the screen keeps the full width and nothing scrolls sideways.
 */
export function SettingsFrame({
  tree,
  children,
}: {
  tree: SettingsTreeHead[];
  children: ReactNode;
}) {
  const pathname = usePathname() ?? "";
  const router = useRouter();
  const [query, setQuery] = useState("");
  const [closed, setClosed] = useState<Set<string>>(new Set());
  const active = activeId(pathname, tree);
  const term = query.trim().toLowerCase();

  const shown = useMemo(
    () =>
      tree
        .map((h) => ({
          ...h,
          groups: h.groups
            .map((g) => ({
              ...g,
              items: g.items.filter(
                (i) =>
                  !term ||
                  t(i.labelKey).toLowerCase().includes(term) ||
                  t(`settings.screens6.groups.${g.id}`).toLowerCase().includes(term),
              ),
            }))
            .filter((g) => g.items.length > 0),
        }))
        .filter((h) => h.groups.length > 0),
    [tree, term],
  );

  const toggle = (id: string) =>
    setClosed((c) => {
      const n = new Set(c);
      if (n.has(id)) n.delete(id);
      else n.add(id);
      return n;
    });

  const hrefOf = new Map<string, string>();
  for (const h of tree) for (const g of h.groups) for (const i of g.items) hrefOf.set(i.id, i.href);

  return (
    <div className="sf">
      <div className="sf-side">
        {/* Below 1100px: one picker, grouped the same way. */}
        <label className="sf-picker">
          <span className="sf-sr">{t("settings.screens6.picker")}</span>
          <select
            className="sf-picker__select hd-focusable"
            value={active ?? ""}
            onChange={(e) => {
              const href = hrefOf.get(e.target.value);
              if (href) router.push(href);
            }}
          >
            {active ? null : <option value="">{t("settings.home.title")}</option>}
            {tree.map((h) =>
              h.groups.map((g) => (
                <optgroup
                  key={g.id}
                  label={`${t(`settings.screens6.heads.${h.id}`)} · ${t(`settings.screens6.groups.${g.id}`)}`}
                >
                  {g.items.map((i) => (
                    <option key={i.id} value={i.id}>
                      {t(i.labelKey)}
                    </option>
                  ))}
                </optgroup>
              )),
            )}
          </select>
        </label>

        <nav className="sf-menu" aria-label={t("settings.screens6.menuLabel")}>
          <div className="sf-find">
            <label className="sf-sr" htmlFor="settings-menu-find">
              {t("settings.screens6.find")}
            </label>
            <Search size={15} aria-hidden="true" className="sf-find__icon" />
            <input
              id="settings-menu-find"
              type="search"
              className="sf-find__input"
              value={query}
              maxLength={60}
              placeholder={t("settings.screens6.find")}
              onChange={(e) => setQuery(e.target.value)}
            />
          </div>
          {shown.length === 0 ? (
            <p className="sf-empty" role="status">
              {t("settings.screens6.noMatch")}
            </p>
          ) : null}
          {shown.map((h) => (
            <div key={h.id} className="sf-head">
              <p className="sf-head__title">{t(`settings.screens6.heads.${h.id}`)}</p>
              {h.groups.map((g) => {
                const I = ICONS[g.icon];
                const name = t(`settings.screens6.groups.${g.id}`);
                const open =
                  term !== "" || !closed.has(g.id) || g.items.some((i) => i.id === active);
                return (
                  <div key={g.id} className="sf-group">
                    <button
                      type="button"
                      className="sf-group__btn hd-focusable"
                      aria-expanded={open}
                      aria-label={t("settings.screens6.toggleGroup", { group: name })}
                      onClick={() => toggle(g.id)}
                    >
                      <span className="sf-group__icon" aria-hidden="true">
                        <I size={15} />
                      </span>
                      <span className="sf-group__name">{name}</span>
                      <ChevronDown
                        size={15}
                        aria-hidden="true"
                        className={`sf-group__chev${open ? "" : " sf-group__chev--shut"}`}
                      />
                    </button>
                    {open ? (
                      <ul className="sf-list">
                        {g.items.map((i) => (
                          <li key={i.id} className="sf-list__row">
                            <Link
                              href={i.href}
                              className="sf-link hd-focusable"
                              aria-current={i.id === active ? "page" : undefined}
                            >
                              {t(i.labelKey)}
                            </Link>
                          </li>
                        ))}
                      </ul>
                    ) : null}
                  </div>
                );
              })}
            </div>
          ))}
        </nav>
      </div>
      <div className="sf-screen">{children}</div>
    </div>
  );
}
