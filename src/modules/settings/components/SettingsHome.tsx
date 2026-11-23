"use client";

import Link from "next/link";
import { usePathname } from "next/navigation";
import { useMemo, useState, type ReactNode } from "react";
import { ChevronRight, Search } from "lucide-react";
import { Icon, type IconName } from "@/core/ui";
import { t } from "@/core/i18n";
import "./settings-home.css";

export interface SettingsHomeItem {
  id: string;
  label: string;
  description: string;
  href: string;
  icon: string;
}

export interface SettingsHomeSection {
  id: string;
  title: string;
  hint: string;
  icon: string;
  items: SettingsHomeItem[];
}

/**
 * The Settings page: every setting the person may open, grouped into plain-language areas, with a
 * "Find a setting" box. `preferences` is the person's own area (left menu colour, profile), shown
 * first and to everyone.
 */
export function SettingsHome({
  sections,
  preferences,
}: {
  sections: SettingsHomeSection[];
  preferences: ReactNode;
}) {
  const [query, setQuery] = useState("");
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

  return (
    <div className="sh">
      <div className="sh-find">
        <label className="sh-find__label" htmlFor="settings-find">
          {t("settings.home.find")}
        </label>
        <div className="sh-find__box">
          <Search size={16} aria-hidden="true" className="sh-find__icon" />
          <input
            id="settings-find"
            type="search"
            className="sh-find__input"
            value={query}
            maxLength={60}
            placeholder={t("settings.home.findPlaceholder")}
            onChange={(e) => setQuery(e.target.value)}
          />
        </div>
      </div>

      {q ? null : (
        <section className="sh-section sh-section--you" aria-labelledby="sh-you">
          <header className="sh-section__head">
            <span className="sh-section__icon" aria-hidden="true">
              <Icon name="users" size={18} />
            </span>
            <div className="sh-section__text">
              <h2 id="sh-you" className="sh-section__title">
                {t("settings.home.sections.you")}
              </h2>
              <p className="sh-section__hint">{t("settings.home.sections.youHint")}</p>
            </div>
          </header>
          <div className="sh-section__body">{preferences}</div>
        </section>
      )}

      {shown.length === 0 ? (
        q ? (
          <p className="sh-empty" role="status">
            {t("settings.home.noMatch")}
          </p>
        ) : null
      ) : (
        <div className="sh-grid">
          {shown.map((s) => (
            <section key={s.id} className="sh-section" aria-labelledby={`sh-${s.id}`}>
              <header className="sh-section__head">
                <span className="sh-section__icon" aria-hidden="true">
                  <Icon name={s.icon as IconName} size={18} />
                </span>
                <div className="sh-section__text">
                  <h2 id={`sh-${s.id}`} className="sh-section__title">
                    {s.title}
                  </h2>
                  <p className="sh-section__hint">{s.hint}</p>
                </div>
              </header>
              <ul className="sh-list">
                {s.items.map((i) => (
                  <li key={i.id}>
                    <Link href={i.href} className="sh-row hd-focusable">
                      <span className="sh-row__icon" aria-hidden="true">
                        <Icon name={i.icon as IconName} size={16} />
                      </span>
                      <span className="sh-row__text">
                        <span className="sh-row__label">{i.label}</span>
                        <span className="sh-row__desc">{i.description}</span>
                      </span>
                      <ChevronRight size={18} aria-hidden="true" className="sh-row__chev" />
                    </Link>
                  </li>
                ))}
              </ul>
            </section>
          ))}
        </div>
      )}
    </div>
  );
}

/** A plain link row for the person's own area (same look as a settings row). */
export function SettingsLinkRow({
  href,
  label,
  description,
  icon,
}: {
  href: string;
  label: string;
  description: string;
  icon: string;
}) {
  return (
    <Link href={href} className="sh-row sh-row--flat hd-focusable">
      <span className="sh-row__icon" aria-hidden="true">
        <Icon name={icon as IconName} size={16} />
      </span>
      <span className="sh-row__text">
        <span className="sh-row__label">{label}</span>
        <span className="sh-row__desc">{description}</span>
      </span>
      <ChevronRight size={18} aria-hidden="true" className="sh-row__chev" />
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
