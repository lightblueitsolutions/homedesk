"use client";

import { useState, type ReactNode } from "react";
import { ChevronDown, Plus } from "lucide-react";
import { t } from "@/core/i18n";
import "./rail-menu.css";

/**
 * The left menu (Ibrahim, 1 Dec 2026): light, compact, in Jobber's sizes. The product name on top,
 * the one big "New first entry" button, the six groups (each folds away) with a count on the rows
 * that have something waiting, and Settings and the signed-in person at the bottom. Labels arrive
 * ready translated; this component holds no text of its own except the fold buttons' words.
 */
export interface RailItem {
  id: string;
  label: string;
  icon: ReactNode;
  /** Shown as a pill when above zero. */
  count?: number;
  /** Paints the count red: something is waiting on a person. */
  alert?: boolean;
  /**
   * Rows shown under this one, indented: the company's workspaces under Workspace home (Ibrahim,
   * 3 Dec 2026). With two or more, the row itself only opens and folds them.
   */
  children?: RailItem[];
}

export interface RailGroup {
  id: string;
  label: string;
  items: RailItem[];
}

/** Groups that start folded: the ones a basic user opens least (Earnings and pay, Reports). */
const FOLDED_AT_START = new Set(["earnings", "reports"]);

export function RailMenu({
  product,
  groups,
  activeId,
  movingId,
  onNavigate,
  onAim,
  create,
  footer,
  search,
  user,
  picker,
  signOut,
}: {
  product: { name: string; mark: ReactNode; sub?: string };
  groups: RailGroup[];
  activeId?: string;
  /** The row just clicked, while its page is on the way: lit at once (DL-5753). */
  movingId?: string;
  onNavigate: (id: string) => void;
  /** The pointer or the keyboard has come to a row: its page may be asked for ahead of the click. */
  onAim?: (id: string) => void;
  /** The big button at the top. Omitted when the person may not make first entries. */
  create?: { label: string; onClick: () => void };
  footer: RailItem[];
  /** The search box ("Jump to"), under the brand as in the approved prototype (DL-2011). */
  search?: ReactNode;
  user?: ReactNode;
  /** The branch picker, shown here when the top bar has no room for it (standard 6.1 section 9.2). */
  picker?: ReactNode;
  /** Sign Out, pinned under the person at the foot of the menu (standard 6.1 section 9.3). */
  signOut?: ReactNode;
}) {
  const lit = movingId ?? activeId;
  // A group the open page sits in is never folded at the start, so the current row is always seen.
  const holdsActive = (g: RailGroup) =>
    g.items.some((i) => i.id === activeId || i.children?.some((k) => k.id === activeId));
  const [folded, setFolded] = useState<Set<string>>(
    () =>
      new Set(groups.filter((g) => FOLDED_AT_START.has(g.id) && !holdsActive(g)).map((g) => g.id)),
  );
  const toggle = (id: string) =>
    setFolded((prev) => {
      const next = new Set(prev);
      if (next.has(id)) next.delete(id);
      else next.add(id);
      return next;
    });

  const [subFolded, setSubFolded] = useState<Set<string>>(() => new Set());
  const toggleSub = (id: string) =>
    setSubFolded((prev) => {
      const next = new Set(prev);
      if (next.has(id)) next.delete(id);
      else next.add(id);
      return next;
    });

  const subRow = (i: RailItem) => (
    <li key={i.id}>
      <button
        type="button"
        className="rail-menu__item rail-menu__item--sub hd-focusable"
        data-active={i.id === lit ? "true" : undefined}
        aria-current={i.id === activeId ? "page" : undefined}
        onPointerEnter={() => onAim?.(i.id)}
        onFocus={() => onAim?.(i.id)}
        onClick={() => onNavigate(i.id)}
      >
        <span className="rail-menu__branch" aria-hidden="true" />
        <span className="rail-menu__label">{i.label}</span>
        {i.count && i.count > 0 ? (
          <span className="rail-menu__count" data-alert={i.alert ? "true" : undefined}>
            {i.count > 99 ? "99+" : i.count}
          </span>
        ) : null}
      </button>
    </li>
  );

  const parentRow = (i: RailItem, kids: RailItem[]) => {
    const isFolded = subFolded.has(i.id);
    const holds = i.id === lit || kids.some((k) => k.id === lit);
    return (
      <li key={i.id} className="rail-menu__parent" data-folded={isFolded ? "true" : undefined}>
        <button
          type="button"
          className="rail-menu__item hd-focusable"
          data-holds-active={holds ? "true" : undefined}
          aria-expanded={!isFolded}
          onClick={() => toggleSub(i.id)}
        >
          <span className="rail-menu__icon" aria-hidden="true">
            {i.icon}
          </span>
          <span className="rail-menu__label">{i.label}</span>
          {i.count && i.count > 0 ? (
            <span className="rail-menu__count" data-alert={i.alert ? "true" : undefined}>
              {i.count > 99 ? "99+" : i.count}
            </span>
          ) : null}
          <ChevronDown size={12} className="rail-menu__chev" aria-hidden="true" />
        </button>
        {isFolded ? null : <ul className="rail-menu__list rail-menu__sub">{kids.map(subRow)}</ul>}
      </li>
    );
  };

  const row = (i: RailItem) =>
    i.children && i.children.length > 1 ? (
      parentRow(i, i.children)
    ) : (
      <li key={i.id}>
        <button
          type="button"
          className="rail-menu__item hd-focusable"
          data-active={i.id === lit ? "true" : undefined}
          aria-current={i.id === activeId ? "page" : undefined}
          onPointerEnter={() => onAim?.(i.id)}
          onFocus={() => onAim?.(i.id)}
          onClick={() => onNavigate(i.id)}
        >
          <span className="rail-menu__icon" aria-hidden="true">
            {i.icon}
          </span>
          <span className="rail-menu__label">{i.label}</span>
          {i.count && i.count > 0 ? (
            <span className="rail-menu__count" data-alert={i.alert ? "true" : undefined}>
              {i.count > 99 ? "99+" : i.count}
            </span>
          ) : null}
        </button>
      </li>
    );

  return (
    <nav className="rail-menu" aria-label={t("shell.nav.main")}>
      <div className="rail-menu__brand">
        <span className="rail-menu__mark">{product.mark}</span>
        <span className="rail-menu__name">
          <b>{product.name}</b>
          {product.sub ? <small>{product.sub}</small> : null}
        </span>
      </div>
      {search ? <div className="rail-menu__search">{search}</div> : null}
      {picker ? <div className="rail-menu__picker">{picker}</div> : null}
      {create ? (
        <button type="button" className="rail-menu__create hd-focusable" onClick={create.onClick}>
          <Plus size={14} strokeWidth={2.4} aria-hidden="true" />
          <span>{create.label}</span>
        </button>
      ) : null}
      <div className="rail-menu__scroll">
        {groups.map((g) => {
          const isFolded = folded.has(g.id);
          return (
            <div
              key={g.id}
              className="rail-menu__group"
              data-folded={isFolded ? "true" : undefined}
            >
              <button
                type="button"
                className="rail-menu__group-head hd-focusable"
                aria-expanded={!isFolded}
                onClick={() => toggle(g.id)}
              >
                <span>{g.label}</span>
                <ChevronDown size={12} aria-hidden="true" />
              </button>
              {isFolded ? null : <ul className="rail-menu__list">{g.items.map(row)}</ul>}
            </div>
          );
        })}
      </div>
      <div className="rail-menu__foot">
        <ul className="rail-menu__list">{footer.map(row)}</ul>
        {user ? <div className="rail-menu__user">{user}</div> : null}
        {signOut ? <div className="rail-menu__signout-row">{signOut}</div> : null}
      </div>
    </nav>
  );
}
