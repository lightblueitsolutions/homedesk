"use client";

import { useEffect } from "react";

/** Buttons that leave a ripple where they are pressed. */
const RIPPLE_SELECTOR = [
  ".hd-btn, .rail-menu__create, .rail-menu__item, .hd-tab",
  // Leads and customers group (UI-M2): buttons and tiles drawn by their own module styles.
  ".leads-button-link, .leads-card__go, .leads-outcome, .cmp-button-link, .cmp-segment button",
  ".cust-seg__btn, .cust-pick__btn, .bk-primary, .bk-secondary, .bk-choice, .bk-chip",
  ".locate-page__share, .msg-wa, .msg-star, .msg-rate__submit",
].join(", ");

function reducedMotion(): boolean {
  return (
    typeof window !== "undefined" &&
    typeof window.matchMedia === "function" &&
    window.matchMedia("(prefers-reduced-motion: reduce)").matches
  );
}

/** Where the sliding thumb of a tab bar sits: over its open tab, measured inside the bar. */
export function thumbBox(
  bar: { left: number; top: number },
  tab: { left: number; top: number; width: number; height: number },
  border = 1,
): { x: number; y: number; w: number; h: number } {
  return {
    x: Math.round(tab.left - bar.left - border),
    y: Math.round(tab.top - bar.top - border),
    w: Math.round(tab.width),
    h: Math.round(tab.height),
  };
}

function placeThumbs(root: ParentNode) {
  root.querySelectorAll<HTMLElement>(".hd-tabs").forEach((bar) => {
    const tab = bar.querySelector<HTMLElement>(".hd-tab--active");
    if (!tab || tab.offsetWidth === 0) {
      bar.removeAttribute("data-look-thumb");
      return;
    }
    const b = thumbBox(bar.getBoundingClientRect(), tab.getBoundingClientRect());
    bar.style.setProperty("--look-thumb-x", `${b.x}px`);
    bar.style.setProperty("--look-thumb-y", `${b.y}px`);
    bar.style.setProperty("--look-thumb-w", `${b.w}px`);
    bar.style.setProperty("--look-thumb-h", `${b.h}px`);
    bar.setAttribute("data-look-thumb", "true");
  });
}

/**
 * The product-wide movement of the new look (DL-2003): a ripple where a button is pressed, and a
 * thumb that slides between tabs. It only decorates what is on the page; it never changes what a
 * button does, adds no button and holds no text. With reduced motion asked for, it does nothing.
 */
export function MotionLayer() {
  useEffect(() => {
    if (reducedMotion()) return;

    const onDown = (e: PointerEvent) => {
      const el = (e.target as Element | null)?.closest<HTMLElement>(RIPPLE_SELECTOR);
      if (!el || (el as HTMLButtonElement).disabled) return;
      const r = el.getBoundingClientRect();
      const size = Math.max(r.width, r.height);
      const dot = document.createElement("span");
      dot.className = "look-ripple";
      dot.setAttribute("aria-hidden", "true");
      dot.style.width = dot.style.height = `${size}px`;
      dot.style.left = `${e.clientX - r.left - size / 2}px`;
      dot.style.top = `${e.clientY - r.top - size / 2}px`;
      if (getComputedStyle(el).position === "static") el.style.position = "relative";
      el.style.overflow = "hidden";
      el.appendChild(dot);
      window.setTimeout(() => dot.remove(), 600);
    };
    document.addEventListener("pointerdown", onDown, { passive: true });

    let frame = 0;
    const schedule = () => {
      cancelAnimationFrame(frame);
      frame = requestAnimationFrame(() => placeThumbs(document));
    };
    schedule();
    // Tabs change class when opened; new screens bring new tab bars.
    const watch = new MutationObserver((records) => {
      if (
        records.some(
          (r) =>
            (r.type === "attributes" && (r.target as Element).classList?.contains("hd-tab")) ||
            (r.type === "childList" && r.addedNodes.length > 0),
        )
      )
        schedule();
    });
    watch.observe(document.body, {
      subtree: true,
      childList: true,
      attributes: true,
      attributeFilter: ["class"],
    });
    window.addEventListener("resize", schedule);

    return () => {
      document.removeEventListener("pointerdown", onDown);
      window.removeEventListener("resize", schedule);
      watch.disconnect();
      cancelAnimationFrame(frame);
    };
  }, []);
  return null;
}
