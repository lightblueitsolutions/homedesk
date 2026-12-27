"use client";
import { answered } from "@/core/idempotency/keyed";

import { useState } from "react";
import { useRouter } from "next/navigation";
import { LogOut, Monitor, Smartphone, Bot } from "lucide-react";
import { ActionButton, Badge, Button, Dialog } from "@/core/ui";
import { t } from "@/core/i18n";
import type { AdminResult } from "../admin-model";
import "./sessions.css";

/** One signed-in device, already formatted on the server in the company's time zone. */
export interface SessionRow {
  sessionId: string;
  device: string;
  place: string | null;
  ip: string | null;
  signedIn: string;
  lastActive: string;
  by: "password" | "code" | null;
  isCurrent: boolean;
  isAssistant: boolean;
  /** It stays signed in, but waits for the second step (standard 8.1 §5.7). */
  owes?: boolean;
  /** Shown in the company-wide list only. */
  staffName?: string;
}

/**
 * Signed-in devices (standard 6.1 §5.5): the person's own (with "Sign out all other devices"), one
 * person's for the Super Admin, or the whole company's. Each device but the one in use can be
 * signed out; the database checks who may end which one again.
 */
export function SessionList({
  rows: loaded,
  showNames = false,
  endOne,
  endOthers,
}: {
  /** null: the list could not be read just now. */
  rows: SessionRow[] | null;
  showNames?: boolean;
  endOne: (sessionId: string) => Promise<AdminResult<{ ended: number }>>;
  endOthers?: () => Promise<AdminResult<{ ended: number }>>;
}) {
  const router = useRouter();
  const rows = loaded ?? [];
  const [confirm, setConfirm] = useState<SessionRow | "others" | null>(null);
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState<string | null>(null);

  async function run() {
    if (!confirm) return;
    setBusy(true);
    const res = await answered(async () =>
      confirm === "others" ? ((await endOthers?.()) ?? { ok: false }) : endOne(confirm.sessionId),
    );
    setBusy(false);
    setConfirm(null);
    setMessage(res?.ok ? t("access.sessions.done") : t("access.sessions.failed"));
    router.refresh();
  }

  const others = rows.filter((r) => !r.isCurrent && !r.isAssistant).length;
  return (
    <div className="hd-sessions">
      {message ? (
        <p className="hd-sessions__note" role="status">
          {message}
        </p>
      ) : null}
      {rows.length === 0 ? (
        <p className="hd-sessions__note">
          {t(loaded ? "access.sessions.none" : "access.sessions.notRead")}
        </p>
      ) : null}
      <ul className="hd-sessions__list">
        {rows.map((r) => {
          const Glyph = r.isAssistant ? Bot : /Android|iOS/.test(r.device) ? Smartphone : Monitor;
          return (
            <li key={r.sessionId} className="hd-sessions__row">
              <Glyph className="hd-sessions__icon" size={20} aria-hidden="true" />
              <div className="hd-sessions__text">
                <p className="hd-sessions__title">
                  {showNames && r.staffName ? <strong>{r.staffName} · </strong> : null}
                  {r.isAssistant ? t("access.sessions.assistant") : r.device}
                  {r.isCurrent ? (
                    <>
                      {" "}
                      <Badge tone="brand">{t("access.sessions.thisDevice")}</Badge>
                    </>
                  ) : null}
                  {r.owes ? (
                    <>
                      {" "}
                      <Badge tone="warn">{t("access.sessions.owes")}</Badge>
                    </>
                  ) : null}
                </p>
                <p className="hd-sessions__meta">
                  {[
                    r.place ?? t("access.sessions.unknownPlace"),
                    r.ip,
                    t("access.sessions.signedIn", { when: r.signedIn }) +
                      (r.by === "code"
                        ? ` ${t("access.sessions.byCode")}`
                        : r.by === "password"
                          ? ` ${t("access.sessions.byPassword")}`
                          : ""),
                    t("access.sessions.lastActive", { when: r.lastActive }),
                  ]
                    .filter(Boolean)
                    .join(" · ")}
                </p>
              </div>
              {r.isCurrent ? null : (
                <Button
                  variant="secondary"
                  size="sm"
                  icon={<LogOut size={16} aria-hidden="true" />}
                  onClick={() => setConfirm(r)}
                >
                  {t("access.sessions.signOut")}
                </Button>
              )}
            </li>
          );
        })}
      </ul>
      {endOthers && others > 0 ? (
        <div className="hd-sessions__foot">
          <Button variant="danger" onClick={() => setConfirm("others")}>
            {t("access.sessions.signOutOthers")}
          </Button>
        </div>
      ) : null}
      <Dialog
        open={confirm !== null}
        onClose={() => setConfirm(null)}
        title={t("access.sessions.confirm")}
        footer={
          <>
            <Button variant="ghost" onClick={() => setConfirm(null)} disabled={busy}>
              {t("access.sessions.cancel")}
            </Button>
            <ActionButton
              busyLabel={t("core.feel.working")}
              doneLabel={false}
              variant="primary"
              onAction={run}
              disabled={busy}
            >
              {t("access.sessions.confirm")}
            </ActionButton>
          </>
        }
      >
        <p>
          {confirm === "others"
            ? t("access.sessions.confirmOthers")
            : confirm
              ? t("access.sessions.confirmOne", {
                  device:
                    showNames && confirm.staffName
                      ? `${confirm.staffName} · ${confirm.isAssistant ? t("access.sessions.assistant") : confirm.device}`
                      : confirm.device,
                })
              : null}
        </p>
      </Dialog>
    </div>
  );
}
