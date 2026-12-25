import { Card } from "@/core/ui";
import { t } from "@/core/i18n";
import { loadMySignIns } from "../server/admin-data";
import "./admin/admin.css";
import type { Formats } from "@/core/regional/bound";

const ENDED = [
  "signed_out",
  "idle",
  "signed_out_everywhere",
  "disabled",
  "locked",
  "password_changed",
  "too_many_code_tries",
];

/** My profile: my own last sign-ins, with device and address (standard 10.3). */
export async function MySignIns({ formats }: { formats: Formats }) {
  const rows = await loadMySignIns(20);
  const when = (iso: string) => formats.dateTime(iso, { seconds: true });
  return (
    <Card title={t("audit.signIns.title")} subtitle={t("audit.signIns.hint", { count: 20 })}>
      {rows.length === 0 ? (
        <p className="app-empty">{t("audit.signIns.empty")}</p>
      ) : (
        <ul className="adm-signins" aria-label={t("audit.signIns.title")}>
          {rows.map((r) => (
            <li key={`${r.startedAt}-${r.lastSeenAt}`}>
              <span>
                <span className="adm-label">{t("audit.signIns.started")}</span>
                {when(r.startedAt)}
              </span>
              <span>
                <span className="adm-label">{t("audit.signIns.device")}</span>
                {r.isAiConnector
                  ? t("audit.signIns.aiConnector")
                  : (r.device ?? t("audit.signIns.unknown"))}
              </span>
              <span>
                <span className="adm-label">{t("audit.signIns.address")}</span>
                {r.ip ?? t("audit.signIns.unknown")}
              </span>
              <span>
                <span className="adm-label">{t("audit.signIns.lastSeen")}</span>
                {when(r.lastSeenAt)}
              </span>
              <span>
                <span className="adm-label">{t("audit.signIns.state")}</span>
                {r.isCurrent
                  ? t("audit.signIns.thisDevice")
                  : r.endedAt
                    ? t(
                        `audit.signIns.ended.${ENDED.includes(r.endedReason ?? "") ? r.endedReason : "other"}`,
                      )
                    : t("audit.signIns.live")}
              </span>
            </li>
          ))}
        </ul>
      )}
    </Card>
  );
}
