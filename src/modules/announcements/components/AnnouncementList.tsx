"use client";

import { answered, keyedAnswer } from "@/core/idempotency/keyed";
import { useState } from "react";
import { useRouter } from "next/navigation";
import { ActionButton, Badge, Button } from "@/core/ui";
import { t } from "@/core/i18n";
import type { AnnouncementErrorKey, AnnouncementResult, MyAnnouncement } from "../model";
import { acknowledgeAnnouncement, markAnnouncementRead } from "../server/actions";
import "./announcements.css";
import { useFormats } from "@/core/regional/RegionalProvider";

export function Errors({ errors }: { errors: AnnouncementErrorKey[] }) {
  if (!errors.length) return null;
  return (
    <div className="ann-error" role="alert">
      {errors.map((e) => (
        <p key={e} style={{ margin: 0 }}>
          {t(`announcements.errors.${e}`)}
        </p>
      ))}
    </div>
  );
}

/** One announcement addressed to the person, with the button that fits it. */
export function AnnouncementCard({
  item,
  compact = false,
  onDone,
}: {
  item: MyAnnouncement;
  /** In the banner: the text is shortened until "Show more" is pressed. */
  compact?: boolean;
  onDone?: () => void;
}) {
  const formats = useFormats();
  const router = useRouter();
  const [open, setOpen] = useState(false);
  const [busy, setBusy] = useState(false);
  const [errors, setErrors] = useState<AnnouncementErrorKey[]>([]);
  const long = item.message.length > 240 || item.message.split("\n").length > 4;
  const waiting = item.isShowing && item.readAt === null;
  const when = new Date(item.showFrom);

  const act = async (run: (id: string) => Promise<AnnouncementResult<null>>) => {
    setBusy(true);
    setErrors([]);
    const r = await answered(() => run(item.id));
    setBusy(false);
    if (!r.ok) {
      setErrors(r.errors);
      return;
    }
    onDone?.();
    router.refresh();
  };

  return (
    <article className="ann-card" data-must={item.mustAcknowledge ? "true" : "false"}>
      <h3 className="ann-card__title">{item.title}</h3>
      <p className="ann-card__meta">
        {item.sender ? t("announcements.from", { name: item.sender }) + " · " : ""}
        {formats.dateTime(when)}
      </p>
      <p className="ann-card__text" data-clamped={compact && long && !open ? "true" : "false"}>
        {item.message}
      </p>
      {compact && long ? (
        <div className="ann-card__actions">
          <Button variant="ghost" size="sm" onClick={() => setOpen((v) => !v)}>
            {open ? t("announcements.showLess") : t("announcements.showMore")}
          </Button>
        </div>
      ) : null}
      <div className="ann-card__actions">
        {waiting && item.mustAcknowledge ? (
          <ActionButton
            busyLabel={t("core.feel.working")}
            doneLabel={false}
            variant="primary"
            disabled={busy}
            onAction={() =>
              act(keyedAnswer(acknowledgeAnnouncement, "AnnouncementList.acknowledge"))
            }
          >
            {t("announcements.acknowledge")}
          </ActionButton>
        ) : null}
        {waiting && !item.mustAcknowledge ? (
          <ActionButton
            busyLabel={t("core.feel.working")}
            doneLabel={false}
            variant="secondary"
            disabled={busy}
            onAction={() => act(keyedAnswer(markAnnouncementRead, "AnnouncementList.read"))}
          >
            {t("announcements.dismiss")}
          </ActionButton>
        ) : null}
        {!waiting && item.mustAcknowledge && item.isAcknowledged ? (
          <Badge tone="brand">{t("announcements.acknowledged")}</Badge>
        ) : null}
        {!waiting && !item.mustAcknowledge && item.readAt ? (
          <Badge tone="neutral">{t("announcements.readBadge")}</Badge>
        ) : null}
        {!item.isShowing ? <Badge tone="neutral">{t("announcements.ended")}</Badge> : null}
      </div>
      <Errors errors={errors} />
    </article>
  );
}

/** "Your announcements": everything addressed to the person in the last 90 days, newest first. */
export function AnnouncementList({ items }: { items: MyAnnouncement[] }) {
  if (items.length === 0) return <p className="ann-muted">{t("announcements.empty")}</p>;
  return (
    <ul className="ann-list">
      {items.map((a) => (
        <li key={a.id}>
          <AnnouncementCard item={a} />
        </li>
      ))}
    </ul>
  );
}
