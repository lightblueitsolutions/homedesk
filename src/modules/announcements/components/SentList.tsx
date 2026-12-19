"use client";
import { keyed } from "@/core/idempotency/keyed";

import { useState } from "react";
import Link from "next/link";
import { useRouter } from "next/navigation";
import { ActionButton, Badge, Button } from "@/core/ui";
import { t } from "@/core/i18n";
import { formatClockTime, formatShortDate } from "@/core/dates";
import { audienceWords, type AnnouncementErrorKey, type SentAnnouncement } from "../model";
import { withdrawAnnouncement } from "../server/actions";
import { Errors } from "./AnnouncementList";
import "./announcements.css";

const TONE = {
  scheduled: "info",
  showing: "brand",
  ended: "neutral",
  withdrawn: "neutral",
} as const;

function SentRow({ item, timeZone }: { item: SentAnnouncement; timeZone: string }) {
  const router = useRouter();
  const [busy, setBusy] = useState(false);
  const [errors, setErrors] = useState<AnnouncementErrorKey[]>([]);
  const [confirm, setConfirm] = useState(false);
  const words = audienceWords(item);
  const live = item.state === "showing" || item.state === "scheduled";
  const day = (iso: string) => {
    const d = new Date(iso);
    return `${formatShortDate(d, timeZone)} ${formatClockTime(d, timeZone)}`;
  };
  return (
    <article className="ann-card">
      <h3 className="ann-card__title">{item.title}</h3>
      <div className="ann-card__actions">
        <Badge tone={TONE[item.state]}>{t(`announcements.state.${item.state}`)}</Badge>
        {item.mustAcknowledge ? <Badge tone="warn">{t("announcements.mustBadge")}</Badge> : null}
      </div>
      <p className="ann-card__meta">
        {item.sender ? t("announcements.from", { name: item.sender }) + " · " : ""}
        {t(words.key, words.vars)} ·{" "}
        {t("announcements.range", { from: day(item.showFrom), until: day(item.showUntil) })}
      </p>
      <p className="ann-counts">
        <span>{t("announcements.counts.recipients", { count: item.recipients })}</span>
        <span>{t("announcements.counts.read", { count: item.read })}</span>
        {item.mustAcknowledge ? (
          <span>{t("announcements.counts.acknowledged", { count: item.acknowledged })}</span>
        ) : null}
      </p>
      <div className="ann-card__actions">
        <Link href={`/announcements/${item.id}`}>{t("announcements.whoRead")}</Link>
        {live && !confirm ? (
          <Button variant="ghost" size="sm" onClick={() => setConfirm(true)}>
            {t("announcements.withdraw")}
          </Button>
        ) : null}
        {live && confirm ? (
          <>
            <ActionButton
              doneLabel={false}
              variant="danger"
              size="sm"
              disabled={busy}
              onAction={async () => {
                setBusy(true);
                setErrors([]);
                const r = await keyed(withdrawAnnouncement)(item.id);
                setBusy(false);
                if (r.ok) router.refresh();
                else setErrors(r.errors);
              }}
            >
              {t("announcements.withdrawConfirm")}
            </ActionButton>
            <Button variant="ghost" size="sm" onClick={() => setConfirm(false)}>
              {t("announcements.withdrawKeep")}
            </Button>
          </>
        ) : null}
      </div>
      <Errors errors={errors} />
    </article>
  );
}

/** What the sender follows: state, who it is for, and how many have read it. */
export function SentList({ items, timeZone }: { items: SentAnnouncement[]; timeZone: string }) {
  return (
    <section className="ann-panel" aria-labelledby="ann-sent-title">
      <h2 id="ann-sent-title" className="ann-panel__title">
        {t("announcements.sent.title")}
      </h2>
      {items.length === 0 ? (
        <p className="ann-muted">{t("announcements.sent.empty")}</p>
      ) : (
        <ul className="ann-list">
          {items.map((a) => (
            <li key={a.id}>
              <SentRow item={a} timeZone={timeZone} />
            </li>
          ))}
        </ul>
      )}
    </section>
  );
}
