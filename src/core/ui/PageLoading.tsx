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
