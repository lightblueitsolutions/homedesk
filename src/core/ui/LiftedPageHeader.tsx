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
 * visually hidden on desktop (the h1 stays in the page for screen readers). From 1280px wide the
 * header's buttons (and any filter a page puts with them) move into the top bar too, beside the
 * title, as in the prototype (DL-2012); narrower, they stay in the page. While they are up there the page keeps its own status
 * line (the top bar has room for the title only), and a page can keep its buttons in the page
 * with liftActions={false} (used where a button removes data, PR 117 review N3). Tabs always stay in the
 * page. Until the page is running, the header already takes the room it will have then
 * (data-lift-wait), so nothing below it moves under a finger (DL-5505). Pages without the office top bar (field, platform, public) have no slot, so nothing
 * changes there.
 */

const SLOT_ID = "app-topbar-title";
const ACTIONS_SLOT_ID = "app-topbar-actions";
/** From this width the top bar has room for the page's buttons beside the title (DL-2012). */
export const LIFT_ACTIONS_QUERY = "(min-width: 1280px)";
const hosts = new Set<HTMLElement>();
const listeners = new Set<() => void>();

const noSubscribe = () => () => {};

const canMatch = () => typeof window.matchMedia === "function";

function subscribeWide(onChange: () => void) {
  if (!canMatch()) return () => {};
  const mq = window.matchMedia(LIFT_ACTIONS_QUERY);
  mq.addEventListener("change", onChange);
  return () => mq.removeEventListener("change", onChange);
}
const isWide = () => canMatch() && window.matchMedia(LIFT_ACTIONS_QUERY).matches;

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
  // Null until the page is running: the server cannot know which header comes first.
  const [first, setFirst] = useState<boolean | null>(null);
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

/** The design system's header, plus a way to keep a page's buttons in the page (DL-2012). */
export type LiftedPageHeaderProps = DS.PageHeaderProps & { liftActions?: boolean };

export function liftPageHeader(Base: ComponentType<DS.PageHeaderProps>) {
  function PageHeader({ liftActions: allowLift = true, ...props }: LiftedPageHeaderProps) {
    const host = useRef<HTMLDivElement>(null);
    const first = useIsFirst(host);
    // The slot is part of the office shell, so it is there for as long as the page is.
    const slot = useSyncExternalStore(
      noSubscribe,
      () => document.getElementById(SLOT_ID),
      () => null,
    );
    const actionsSlot = useSyncExternalStore(
      noSubscribe,
      () => document.getElementById(ACTIONS_SLOT_ID),
      () => null,
    );
    const wide = useSyncExternalStore(subscribeWide, isWide, () => false);
    const lifted = first === true && slot !== null;
    // The real buttons move (not a copy), so each can be pressed and reached once (DL-2012).
    const liftActions =
      allowLift && lifted && wide && actionsSlot !== null && props.actions != null;
    const crumbs = props.breadcrumbs?.filter(Boolean) ?? [];
    return (
      <div
        ref={host}
        className="hd-page-head-host"
        data-lifted={lifted ? "true" : undefined}
        data-lifted-actions={liftActions ? "true" : undefined}
        data-lift-wait={
          first !== null ? undefined : allowLift && props.actions != null ? "actions" : "title"
        }
        // A page that keeps its buttons shows them from the first paint (PR 117 re-review R1).
        data-keep-actions={allowLift ? undefined : "true"}
      >
        <Base {...props} actions={liftActions ? undefined : props.actions} />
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
        {liftActions
          ? createPortal(<div className="app-topbar__actions">{props.actions}</div>, actionsSlot)
          : null}
      </div>
    );
  }
  return PageHeader;
}
