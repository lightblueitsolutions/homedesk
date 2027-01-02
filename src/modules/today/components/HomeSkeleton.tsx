import { Skeleton, SkeletonArea } from "@/core/ui/skeleton";
import { SkeletonTile } from "@/core/ui/page-skeleton";
import "./today.css";

/** One home panel while it loads: its title line and a few rows, in the panel's own frame. */
function Panel({ rows, tall }: { rows: number; tall?: number }) {
  return (
    <div className="today-home__panel today-home__skel" aria-hidden="true">
      <Skeleton height={16} width="40%" />
      {tall ? <Skeleton height={tall} width="100%" /> : null}
      {Array.from({ length: rows }, (_, i) => (
        <Skeleton key={i} height={36} width="100%" />
      ))}
    </div>
  );
}

/**
 * The home page while it loads (standard 8.1 section 25.1): the same grid as HomePanels, so the
 * panels land where their grey blocks were. Server-safe: shown on the very first paint.
 */
export function HomeSkeleton() {
  return (
    <SkeletonArea className="hd-skel-page today">
      <div className="hd-skel-page__title" aria-hidden="true">
        <Skeleton height={28} width="min(280px, 60%)" />
        <span className="hd-skel-page__actions">
          <Skeleton height={36} width={150} radius={10} className="hd-skel--fixed" />
          <Skeleton height={36} width={96} radius={10} className="hd-skel--fixed" />
        </span>
      </div>
      <div className="today-home">
        <div className="today-home__grid today-home__grid--main">
          <Panel rows={3} />
          <Panel rows={3} />
        </div>
        <div className="today-home__figures">
          <SkeletonTile />
          <SkeletonTile />
          <SkeletonTile />
          <SkeletonTile />
        </div>
        <div className="today-home__grid today-home__grid--main">
          <Panel rows={5} />
          <Panel rows={5} />
        </div>
        <div className="today-home__grid today-home__grid--main">
          <Panel rows={2} tall={180} />
          <Panel rows={3} />
        </div>
      </div>
    </SkeletonArea>
  );
}
