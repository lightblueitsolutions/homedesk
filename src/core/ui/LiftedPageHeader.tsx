"use client";

import {
  useLayoutEffect,
  useRef,
  useState,
  useSyncExternalStore,
  type ComponentType,
  type RefObject,
} from "react";
import { createPortal } from "react-dom";
import type * as DS from "./ds/types";

/**
 * The page title in the top bar, as in the approved prototype (DL-2011).
 *
 * Each page still renders the design system's PageHeader in place, so the page reads the same
 * before the browser script starts and to screen readers. Once the page is running, the first
 * header on the page shows a copy of its title, section name and status line in the top bar's
 * title slot (#app-topbar-title), marked hidden from screen readers, and its own title line is
 * visually hidden on desktop (the h1 stays in the page for screen readers). Buttons and tabs stay
 * in the page, so no button moves. Pages without the office top bar (field, platform, public)
 * have no slot, so nothing changes there.
 */

const SLOT_ID = "app-topbar-title";
const hosts = new Set<HTMLElement>();
const listeners = new Set<() => void>();

const noSubscribe = () => () => {};

/** The header that comes first on the page, by position in the page (not by mount order). */
function firstHost(): HTMLElement | null {
  let first: HTMLElement | null = null;
  for (const h of hosts) {
    if (!first || first.compareDocumentPosition(h) & Node.DOCUMENT_POSITION_PRECEDING) first = h;
  }
  return first;
}

function announce() {
  for (const l of listeners) l();
}

// A layout effect, so on a move between pages the title is in the top bar before the browser
// paints, with no jump (PR 112 review, S1).
function useIsFirst(host: RefObject<HTMLDivElement | null>) {
  const [first, setFirst] = useState(false);
  useLayoutEffect(() => {
    const el = host.current;
    if (!el) return;
    hosts.add(el);
    const update = () => setFirst(firstHost() === el);
    listeners.add(update);
    announce();
    return () => {
      hosts.delete(el);
      listeners.delete(update);
      announce();
    };
  }, [host]);
  return first;
}

export function liftPageHeader(Base: ComponentType<DS.PageHeaderProps>) {
  function PageHeader(props: DS.PageHeaderProps) {
    const host = useRef<HTMLDivElement>(null);
    const first = useIsFirst(host);
    // The slot is part of the office shell, so it is there for as long as the page is.
    const slot = useSyncExternalStore(
      noSubscribe,
      () => document.getElementById(SLOT_ID),
      () => null,
    );
    const lifted = first && slot !== null;
    const crumbs = props.breadcrumbs?.filter(Boolean) ?? [];
    return (
      <div ref={host} className="hd-page-head-host" data-lifted={lifted ? "true" : undefined}>
        <Base {...props} />
        {lifted
          ? createPortal(
              // A copy for the eye only: hidden from screen readers, and inert so a link or button in
              // the status line can never take keyboard focus twice.
              <div className="app-topbar__heading" aria-hidden="true" inert>
                <span className="app-topbar__heading-title">{props.title}</span>
                {crumbs.length ? (
                  <span className="app-topbar__heading-crumbs">{crumbs.join(" · ")}</span>
                ) : null}
                {props.meta ? (
                  <span className="app-topbar__heading-meta">
                    <span className="app-topbar__live" />
                    {props.meta}
                  </span>
                ) : null}
              </div>,
              slot,
            )
          : null}
      </div>
    );
  }
  return PageHeader;
}
