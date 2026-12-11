import { t } from "@/core/i18n";
import "./loading.css";

/**
 * What a screen shows the moment it is opened, while its data is still on the way: grey blocks
 * in the shape of a page. It has no data of its own, so Next.js can send it ahead of the click and
 * the screen changes at once (the slow-clicks audit, December 2026).
 */
export function PageLoading({ variant = "page" }: { variant?: "page" | "phone" }) {
  return (
    <div className={`hd-loading hd-loading--${variant}`} role="status" aria-live="polite">
      <span className="hd-loading__label">{t("shell.loading.page")}</span>
      <div className="hd-loading__bar hd-loading__bar--title" />
      <div className="hd-loading__row">
        <div className="hd-loading__bar hd-loading__bar--tile" />
        <div className="hd-loading__bar hd-loading__bar--tile" />
        <div className="hd-loading__bar hd-loading__bar--tile" />
      </div>
      <div className="hd-loading__bar hd-loading__bar--block" />
      <div className="hd-loading__bar hd-loading__bar--line" />
      <div className="hd-loading__bar hd-loading__bar--line hd-loading__bar--short" />
    </div>
  );
}

/**
 * The first paint of a signed-in area before its menu and top bar are ready: a plain menu column
 * and a top bar strip around the page blocks. Only seen on a full page load; clicks inside the app
 * keep the real menu and show PageLoading in the page area.
 */
export function ShellLoading({ rail = true }: { rail?: boolean }) {
  return (
    <div className={`hd-loading-shell${rail ? " hd-loading-shell--rail" : ""}`}>
      {rail ? <div className="hd-loading-shell__rail" aria-hidden="true" /> : null}
      <div className="hd-loading-shell__main">
        <div className="hd-loading-shell__top" aria-hidden="true" />
        <PageLoading variant={rail ? "page" : "phone"} />
      </div>
    </div>
  );
}
