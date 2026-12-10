"use client";

import Link from "next/link";
import { usePathname } from "next/navigation";
import { useEffect, useMemo, useRef, useState, type ReactNode } from "react";
import {
  Building2,
  ChevronRight,
  Columns3,
  Ellipsis,
  Search,
  Truck,
  UserRound,
  Users,
  Wallet,
  type LucideIcon,
} from "lucide-react";
import { t } from "@/core/i18n";
import "./settings-home.css";

/** Who may change a setting, shown as a small chip on its row (prototype "Each person" / "Owner only"). */
export type SettingsScope = "person" | "ownerOnly" | "roles" | "everyone";

export interface SettingsHomeItem {
  id: string;
  label: string;
  description: string;
  href: string;
  icon: string;
  scope: SettingsScope;
}

export interface SettingsHomeSection {
  id: string;
  title: string;
  hint: string;
  icon: string;
  items: SettingsHomeItem[];
}

/** The section icons of the approved prototype (Company, Orders, Field, Money, Customers). */
const SECTION_ICONS: Record<string, LucideIcon> = {
  you: UserRound,
  company: Building2,
  orders: Columns3,
  field: Truck,
  money: Wallet,
  customers: Users,
  more: Ellipsis,
};

const YOU = "you";

/**
 * The Settings page in the approved prototype layout (DL-2240): a section list on the left and one
 * white panel per section on the right. Each row shows the setting's name and one line on what it
 * changes, a chip saying who may change it, and an arrow (it opens its own screen) or a toggle (it
 * changes right here). "Find a setting" sits at the top of the section list. `preferences` is the
 * person's own section, shown first and to everyone. Rows are only what the person may open.
 */
export function SettingsHome({
  sections,
  preferences,
  youTitle,
}: {
  sections: SettingsHomeSection[];
  preferences: ReactNode;
  youTitle: string;
}) {
  const [query, setQuery] = useState("");
  const [current, setCurrent] = useState(YOU);
  const q = query.trim().toLowerCase();
  const shown = useMemo(() => {
    if (!q) return sections;
    return sections
      .map((s) => ({
        ...s,
        items: s.items.filter((i) =>
          `${i.label} ${i.description} ${s.title}`.toLowerCase().includes(q),
        ),
      }))
      .filter((s) => s.items.length > 0);
  }, [sections, q]);

  const nav = useMemo(
    () => [
      ...(q ? [] : [{ id: YOU, title: youTitle }]),
      ...shown.map((s) => ({ id: s.id, title: s.title })),
    ],
    [q, shown, youTitle],
  );

  // The section list follows the reading position: the last panel whose top has passed the bar.
  const panels = useRef<HTMLDivElement>(null);
  useEffect(() => {
    const root = panels.current;
    if (!root || typeof IntersectionObserver === "undefined") return;
    const seen = new Map<string, boolean>();
    const io = new IntersectionObserver(
      (entries) => {
        for (const e of entries)
          seen.set((e.target as HTMLElement).dataset.section!, e.isIntersecting);
        const first = nav.find((n) => seen.get(n.id));
        if (first) setCurrent(first.id);
      },
      { rootMargin: "-80px 0px -55% 0px" },
    );
    root.querySelectorAll<HTMLElement>("[data-section]").forEach((el) => io.observe(el));
    return () => io.disconnect();
  }, [nav]);

  const jump = (id: string) => {
    setCurrent(id);
    const el = document.getElementById(`set-${id}`);
    if (!el) return;
    const reduce = window.matchMedia?.("(prefers-reduced-motion: reduce)").matches;
    el.scrollIntoView({ behavior: reduce ? "auto" : "smooth", block: "start" });
    el.classList.remove("shp-panel--flash");
    // Restart the short glow that marks the panel just opened.
    void el.offsetWidth;
    el.classList.add("shp-panel--flash");
  };

  return (
    <div className="shp">
      <div className="shp-side">
        <div className="shp-find">
          <label className="shp-sr" htmlFor="settings-find">
            {t("settings.home.find")}
          </label>
          <Search size={15} aria-hidden="true" className="shp-find__icon" />
          <input
            id="settings-find"
            type="search"
            className="shp-find__input"
            value={query}
            maxLength={60}
            placeholder={t("settings.home.findPlaceholder")}
            onChange={(e) => setQuery(e.target.value)}
          />
        </div>
        {nav.length > 0 ? (
          <nav className="shp-nav" aria-label={t("settings.home.sectionsLabel")}>
            {nav.map((n) => {
              const I = SECTION_ICONS[n.id] ?? Ellipsis;
              return (
                <button
                  key={n.id}
                  type="button"
                  className="shp-nav__item hd-focusable"
                  aria-current={current === n.id ? "true" : undefined}
                  onClick={() => jump(n.id)}
                >
                  <I size={16} aria-hidden="true" />
                  <span className="shp-nav__text">{n.title}</span>
                </button>
              );
            })}
          </nav>
        ) : null}
      </div>

      <div className="shp-panels" ref={panels}>
        {q ? null : (
          <SettingsPanel id={YOU} title={youTitle}>
            {preferences}
          </SettingsPanel>
        )}
        {shown.length === 0 && q ? (
          <p className="shp-empty" role="status">
            {t("settings.home.noMatch")}
          </p>
        ) : null}
        {shown.map((s) => (
          <SettingsPanel key={s.id} id={s.id} title={s.title}>
            {s.items.map((i) => (
              <SettingsLinkRow
                key={i.id}
                href={i.href}
                label={i.label}
                description={i.description}
                scope={i.scope}
              />
            ))}
          </SettingsPanel>
        ))}
      </div>
    </div>
  );
}

function SettingsPanel({
  id,
  title,
  children,
}: {
  id: string;
  title: string;
  children: ReactNode;
}) {
  const I = SECTION_ICONS[id] ?? Ellipsis;
  return (
    <section className="shp-panel" id={`set-${id}`} data-section={id} aria-labelledby={`sh-${id}`}>
      <header className="shp-panel__head">
        <span className="shp-panel__icon" aria-hidden="true">
          <I size={14} />
        </span>
        <h2 id={`sh-${id}`} className="shp-panel__title">
          {title}
        </h2>
      </header>
      <div className="shp-rows">{children}</div>
    </section>
  );
}

/** The chip on a row that says who may change the setting. */
export function SettingsScopeChip({ scope }: { scope: SettingsScope }) {
  return <span className="shp-chip">{t(`settings.home.scope.${scope}`)}</span>;
}

/** A row that opens a setting's own screen: name, one line, who may change it, arrow. */
export function SettingsLinkRow({
  href,
  label,
  description,
  scope,
}: {
  href: string;
  label: string;
  description: string;
  scope: SettingsScope;
}) {
  return (
    <Link href={href} className="shp-row shp-row--link hd-focusable">
      <span className="shp-row__text">
        <span className="shp-row__label">{label}</span>
        {description ? <span className="shp-row__desc">{description}</span> : null}
      </span>
      <SettingsScopeChip scope={scope} />
      <ChevronRight size={18} aria-hidden="true" className="shp-row__chev" />
    </Link>
  );
}

/** "All settings" link at the top of every settings screen, back to the Settings page. */
export function BackToSettings() {
  const pathname = usePathname();
  if (pathname === "/settings") return null;
  return (
    <Link href="/settings" className="sh-back hd-focusable">
      <ChevronRight size={16} aria-hidden="true" className="sh-back__chev" />
      {t("settings.home.allSettings")}
    </Link>
  );
}
