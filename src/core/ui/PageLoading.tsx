import Image from "next/image";
import { t } from "@/core/i18n";
import { PageSkeleton, type PageShape } from "./skeleton";
import "./loading.css";

/**
 * What a screen shows the moment it is opened, while its data is still on the way: grey blocks
 * in the shape of the screen (standard 8.1 section 25.1). It has no data of its own, so Next.js
 * can send it ahead of the click and the screen changes at once (the slow-clicks audit, December
 * 2026). Pick the `shape` that matches the screen; see PageSkeleton.
 */
export function PageLoading({
  variant = "page",
  shape,
}: {
  variant?: "page" | "phone";
  shape?: PageShape;
}) {
  return (
    <PageSkeleton
      shape={shape ?? (variant === "phone" ? "phone" : "page")}
      phone={variant === "phone"}
    />
  );
}

/**
 * The first paint of a signed-in area before its menu and top bar are ready: a plain menu column
 * and a top bar strip around the page blocks. Only seen on a full page load; clicks inside the app
 * keep the real menu and show PageLoading in the page area.
 *
 * It carries the product mark and name where the real menu shows them. This frame is the only part
 * of a signed-in page that the browser can paint before any data arrives, so without real words or
 * a picture in it the browser counts nothing as shown until the menu itself is revealed; React holds
 * that reveal back by up to 300 ms after the first paint (its batched reveals), which made the first
 * visible content on a slow 4G connection land at about 0.55 s or 0.9 s by chance (docs/perf-feel.md).
 */
function Brand() {
  return (
    <span className="hd-loading-shell__brand">
      <Image src="/brand/homedesk-mark.svg" alt="" width={26} height={26} loading="eager" />
      <b>{t("shell.product.name")}</b>
    </span>
  );
}

export function ShellLoading({ rail = true }: { rail?: boolean }) {
  return (
    <div className={`hd-loading-shell${rail ? " hd-loading-shell--rail" : ""}`}>
      {rail ? (
        <div className="hd-loading-shell__rail" aria-hidden="true">
          <Brand />
        </div>
      ) : null}
      <div className="hd-loading-shell__main">
        <div className="hd-loading-shell__top" aria-hidden="true">
          <Brand />
        </div>
        <PageLoading variant={rail ? "page" : "phone"} />
      </div>
    </div>
  );
}
