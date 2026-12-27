"use client";
import { keyed } from "@/core/idempotency/keyed";
import type { WithKey } from "@/core/idempotency/keyed";

import Link from "next/link";
import { useRouter } from "next/navigation";
import { useState } from "react";
import { t } from "@/core/i18n";
import { Button, Card } from "@/core/ui";
import { reasonKey } from "../model";
import "./offline.css";
import { useFormats } from "@/core/regional/RegionalProvider";

export interface ConflictRow {
  id: string;
  job_id: string;
  job_number: string;
  branch: string;
  change_kind: "stage" | "note" | "photo" | "payment";
  overwritten: Record<string, unknown>;
  winning: Record<string, unknown>;
  changed_offline_at: string;
  synced_at: string;
  reviewed_at: string | null;
  reviewed_by: string | null;
  made_by: string | null;
  can_review: boolean;
}

type Review = (
  id: string,
) => Promise<{ ok: true; data: { id: string } } | { ok: false; error: string }>;

/** One side of a conflict, in plain words. */
function describe(
  v: Record<string, unknown>,
  kind: ConflictRow["change_kind"],
  money: (amount: string) => string,
): string {
  if (typeof v.refused === "string")
    return t("offline.conflicts.value.refused", { reason: t(reasonKey(v.refused)) });
  if (kind === "payment")
    return t("offline.conflicts.value.payment", {
      amount: v.amount ? money(String(v.amount)) : "",
      kind: String(v.payment_kind ?? ""),
    });
  if (kind === "note") return t("offline.conflicts.value.note", { note: String(v.note ?? "") });
  return t("offline.conflicts.value.stage", { stage: String(v.stage_name ?? v.stage_tag ?? "") });
}

export function ConflictList({
  rows,
  showReviewed,
  currency,
  review,
}: {
  rows: ConflictRow[];
  showReviewed: boolean;
  currency: string;
  review: WithKey<Review>;
}) {
  const router = useRouter();
  const formats = useFormats();
  const money = (amount: string) => formats.money(amount, currency);
  const [busy, setBusy] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);
  const time = (iso: string) => formats.dateTime(iso);
  const mark = async (id: string) => {
    setBusy(id);
    setError(null);
    const r = await keyed(
      review,
      "ConflictList.review",
    )(id).catch(() => ({ ok: false as const, error: "failed" }));
    setBusy(null);
    if (!r.ok) setError(t("offline.conflicts.failed"));
    else router.refresh();
  };
  return (
    <div className="offline-conflicts">
      <p>{t("offline.conflicts.intro")}</p>
      <p>
        <Link href={showReviewed ? "/offline-changes" : "/offline-changes?reviewed=1"}>
          {showReviewed ? t("offline.conflicts.title") : t("offline.conflicts.showReviewed")}
        </Link>
      </p>
      {error ? (
        <p className="field-note field-note--error" role="alert">
          {error}
        </p>
      ) : null}
      {rows.length === 0 ? <p>{t("offline.conflicts.empty")}</p> : null}
      {rows.map((r) => (
        <Card key={r.id}>
          <div className="offline-conflict">
            <strong>
              {t("field.job.title", { number: r.job_number })} ·{" "}
              {t(`offline.conflicts.kind.${r.change_kind}`)} · {r.branch}
            </strong>
            <span>
              {t("offline.conflicts.madeBy", {
                name: r.made_by ?? "",
                time: time(r.changed_offline_at),
                sent: time(r.synced_at),
              })}
            </span>
            <div className="offline-conflict__pair">
              <div className="offline-conflict__side">
                <strong>{t("offline.conflicts.lost")}</strong>
                <p>{describe(r.overwritten, r.change_kind, money)}</p>
              </div>
              <div className="offline-conflict__side">
                <strong>{t("offline.conflicts.won")}</strong>
                <p>{describe(r.winning, r.change_kind, money)}</p>
              </div>
            </div>
            <div>
              <Link href={`/jobs/${r.job_id}`}>{t("offline.conflicts.openJob")}</Link>
            </div>
            {r.reviewed_at ? (
              <span>{t("offline.conflicts.reviewed", { name: r.reviewed_by ?? "" })}</span>
            ) : r.can_review ? (
              <div>
                <Button variant="primary" onClick={() => mark(r.id)} disabled={busy === r.id}>
                  {t("offline.conflicts.review")}
                </Button>
              </div>
            ) : null}
          </div>
        </Card>
      ))}
    </div>
  );
}
