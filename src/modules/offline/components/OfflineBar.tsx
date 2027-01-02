"use client";

import { useRouter } from "next/navigation";
import { useCallback, useEffect, useRef, useState } from "react";
import { t } from "@/core/i18n";
import { listQueue, listResults } from "../store";
import { flush, queueOf, refreshPack, warmShell, type PhotoSender } from "../sync";
import { useOnline } from "./useOnline";
import "./offline.css";

/**
 * The field screens' offline bar (Phase 3 section 15): "You are offline" with the way to the
 * offline screen, and how many changes wait to be sent. Behind it, while online and the company has
 * offline mode on: keeps today's jobs on the phone, keeps the offline screen ready, and sends any
 * waiting changes in order. Shows nothing when there is nothing to say.
 */
export function OfflineBar({ photos }: { photos?: PhotoSender }) {
  const router = useRouter();
  const online = useOnline();
  const [enabled, setEnabled] = useState(false);
  const [waiting, setWaiting] = useState(0);
  const [attention, setAttention] = useState(0);
  const [others, setOthers] = useState(0);
  const [stoppedBy, setStoppedBy] = useState<string | null>(null);
  const busy = useRef(false);

  const cycle = useCallback(async () => {
    if (busy.current || navigator.onLine === false) return;
    busy.current = true;
    try {
      const pack = await refreshPack();
      if (!pack) return;
      setEnabled(pack.enabled);
      if (pack.enabled) void warmShell();
      const owner = { staffId: pack.staff_id, tenantId: pack.tenant_id };
      const before = (await queueOf(owner.staffId, owner.tenantId)).length;
      const sum = before ? await flush(owner, photos) : null;
      setStoppedBy(sum?.stoppedBy ?? null);
      setWaiting((await queueOf(owner.staffId, owner.tenantId)).length);
      // Changes another person left on this phone (shared phone, DL-1589): a count only, never
      // what they are, so someone can tell that person or the desk.
      setOthers(
        (await listQueue()).filter(
          (q) => q.ownerStaffId !== owner.staffId || q.tenantId !== owner.tenantId,
        ).length,
      );
      setAttention(
        (await listResults()).filter(
          (r) => r.ownerStaffId === owner.staffId && (r.outcome !== "applied" || r.conflict),
        ).length,
      );
      if (sum && sum.sent > 0) {
        // The jobs moved on the server: the saved copy and this screen catch up.
        await refreshPack();
        router.refresh();
      }
    } finally {
      busy.current = false;
    }
  }, [photos, router]);

  useEffect(() => {
    void cycle();
    const on = () => void cycle();
    const visible = () => {
      if (document.visibilityState === "visible") void cycle();
    };
    window.addEventListener("online", on);
    document.addEventListener("visibilitychange", visible);
    return () => {
      window.removeEventListener("online", on);
      document.removeEventListener("visibilitychange", visible);
    };
  }, [cycle]);

  if (online && !waiting && !attention) {
    return others ? (
      <p className="offline-bar offline-bar--info" role="status">
        <span>{t("offline.bar.others", { count: others })}</span>
      </p>
    ) : null;
  }
  if (!online && !enabled) {
    return (
      <p className="offline-bar" role="status">
        {t("offline.bar.offlineOff")}
      </p>
    );
  }
  return (
    <p
      className={`offline-bar ${online ? "offline-bar--info" : ""}`}
      role="status"
      aria-live="polite"
    >
      <span>
        {!online
          ? t("offline.bar.offline")
          : waiting
            ? stoppedBy === "offline_off"
              ? t("offline.bar.waitingOff", { count: waiting })
              : stoppedBy === "company_read_only"
                ? t("offline.bar.waitingReadOnly", { count: waiting })
                : t("offline.bar.waiting", { count: waiting })
            : t("offline.bar.attention", { count: attention })}
      </span>
      {/* A plain link: the offline screen loads even when the app's own navigation cannot. */}
      <a className="offline-bar__link" href="/offline">
        {t("offline.bar.open")}
      </a>
    </p>
  );
}
