"use client";
import { answered, keyedAnswer } from "@/core/idempotency/keyed";
import type { WithKey } from "@/core/idempotency/keyed";

import { useState } from "react";
import { useRouter } from "next/navigation";
import { Button, Dialog } from "@/core/ui";
import { t } from "@/core/i18n";
import type { MessagingErrorKey, MessagingResult } from "../model";
import type { MessagesPanelData } from "../server/data";
import type { PreparedMessage } from "../server/actions";
import type { SmsOptionResult } from "@/modules/sms-options/model";
import { LinkSmsButton } from "@/modules/sms-options/ui/LinkSmsButton";
import "./messaging.css";
import { useFormats } from "@/core/regional/RegionalProvider";

export interface MessagesPanelActions {
  openTemplate: WithKey<
    (input: { jobId: string; templateId: string }) => Promise<MessagingResult<PreparedMessage>>
  >;
  sendRatingLink: WithKey<(input: { jobId: string }) => Promise<MessagingResult<PreparedMessage>>>;
  openGoogleReview: WithKey<
    (input: { jobId: string }) => Promise<MessagingResult<PreparedMessage>>
  >;
}

const stars = (n: number) => t("messaging.panel.stars", { n });

/**
 * The job's Messages panel (Phase 1 sections 7.4 and 11): a button per message template, "Send
 * rating link" after Completed, the Google review prompt after a good rating, and the log of what
 * was opened. Each button first shows the message; "Open WhatsApp" then opens wa.me.
 */
export function MessagesPanel({
  jobId,
  panel,
  actions,
  ratingSms,
}: {
  jobId: string;
  panel: MessagesPanelData;
  actions: MessagesPanelActions;
  /** "Send by SMS" beside "Send rating link" (Phase 3 section 14), when the company has it on. */
  ratingSms?:
    | ((input: { jobId: string; requestKey: string }) => Promise<SmsOptionResult<{ sent: true }>>)
    | null;
}) {
  const router = useRouter();
  const formats = useFormats();
  const [busy, setBusy] = useState(false);
  const [errors, setErrors] = useState<MessagingErrorKey[]>([]);
  const [ready, setReady] = useState<PreparedMessage | null>(null);
  // A link the customer may still be using: asked before a new one replaces it (review S1).
  const [confirm, setConfirm] = useState<{
    text: string;
    go: () => Promise<MessagingResult<PreparedMessage>>;
  } | null>(null);

  const run = async (work: () => Promise<MessagingResult<PreparedMessage>>) => {
    setBusy(true);
    setErrors([]);
    const r = await answered(work);
    setBusy(false);
    if (!r.ok) {
      setErrors(r.errors);
      return;
    }
    setReady(r.data);
    router.refresh();
  };

  /** Runs the work, first asking when it would replace a link the customer may still be using. */
  const send = (
    replaces: "rating" | "tracking" | null,
    work: () => Promise<MessagingResult<PreparedMessage>>,
  ) => {
    const live =
      replaces === "rating"
        ? panel.rating_link?.state === "open"
        : replaces === "tracking"
          ? panel.tracking_link_live
          : false;
    if (!live) {
      void run(work);
      return;
    }
    setConfirm({
      text:
        replaces === "rating"
          ? t("messaging.panel.replaceRating", {
              sent: panel.rating_link ? formats.dateTime(panel.rating_link.sent_at) : "",
            })
          : t("messaging.panel.replaceTracking"),
      go: work,
    });
  };
  const replacesOf = (whenUsed: string) =>
    whenUsed === "completed_rating"
      ? ("rating" as const)
      : whenUsed === "dispatched_tracking"
        ? ("tracking" as const)
        : null;

  const canSend = panel.can_message && panel.has_mobile;
  // The Completed message carries the rating link: offered only when a link can be sent.
  const ratingReady = panel.ratings_on && panel.is_completed && !panel.is_rated;
  const templates = panel.templates.filter(
    (tpl) => tpl.when_used !== "completed_rating" || ratingReady,
  );
  const link = panel.rating_link;
  const ratingNote = !panel.ratings_on
    ? t("messaging.panel.ratingsOff")
    : panel.is_rated
      ? t("messaging.panel.rated")
      : !panel.is_completed
        ? t("messaging.panel.ratingAfterCompleted")
        : link?.state === "open"
          ? t("messaging.panel.ratingLinkOpen", {
              sent: formats.dateTime(link.sent_at),
              until: formats.dateTime(link.expires_at),
            })
          : link?.state === "expired"
            ? t("messaging.panel.ratingLinkExpired")
            : null;

  return (
    <section className="msg-panel" aria-labelledby={`msg-title-${jobId}`}>
      <h2 className="msg-panel__title" id={`msg-title-${jobId}`}>
        {t("messaging.panel.title")}
      </h2>
      {!panel.has_mobile ? (
        <p className="msg-muted">{t("messaging.panel.noMobile")}</p>
      ) : !panel.can_message ? (
        <p className="msg-muted">{t("messaging.panel.notAllowed")}</p>
      ) : (
        <p className="msg-muted">{t("messaging.panel.intro")}</p>
      )}

      {canSend ? (
        templates.length ? (
          <div className="msg-buttons">
            {templates.map((tpl) => (
              <Button
                key={tpl.id}
                variant="secondary"
                disabled={busy}
                onClick={() =>
                  send(replacesOf(tpl.when_used), () =>
                    keyedAnswer(
                      actions.openTemplate,
                      "MessagesPanel.openTemplate",
                    )({ jobId, templateId: tpl.id }),
                  )
                }
              >
                {tpl.name}
              </Button>
            ))}
          </div>
        ) : (
          <p className="msg-muted">{t("messaging.panel.noTemplates")}</p>
        )
      ) : null}

      {ratingNote ? <p className="msg-muted">{ratingNote}</p> : null}
      {canSend && ratingReady ? (
        <div className="msg-buttons">
          <Button
            variant="primary"
            disabled={busy}
            onClick={() =>
              send("rating", () =>
                keyedAnswer(actions.sendRatingLink, "MessagesPanel.sendRatingLink")({ jobId }),
              )
            }
          >
            {t("messaging.panel.sendRating")}
          </Button>
          {ratingSms ? (
            <LinkSmsButton
              jobId={jobId}
              kind="rating"
              send={ratingSms}
              onSent={() => router.refresh()}
            />
          ) : null}
        </div>
      ) : null}

      {panel.rating ? (
        <dl className="msg-rating">
          {panel.rating.product !== null ? (
            <div>
              <dt>{t("messaging.panel.ratingProduct")}</dt>
              <dd className="msg-stars-inline">{stars(panel.rating.product)}</dd>
            </div>
          ) : null}
          {panel.rating.driver !== null ? (
            <div>
              <dt>{t("messaging.panel.ratingDriver")}</dt>
              <dd className="msg-stars-inline">{stars(panel.rating.driver)}</dd>
            </div>
          ) : null}
          {panel.rating.service !== null ? (
            <div>
              <dt>{t("messaging.panel.ratingService")}</dt>
              <dd className="msg-stars-inline">{stars(panel.rating.service)}</dd>
            </div>
          ) : null}
          {panel.rating.comment ? (
            <div>
              <dt>{t("messaging.panel.ratingComment")}</dt>
              <dd>{panel.rating.comment}</dd>
            </div>
          ) : null}
        </dl>
      ) : null}

      {panel.google_prompt && canSend ? (
        panel.has_review_link ? (
          <div className="msg-note">
            <p className="msg-muted">{t("messaging.panel.googlePrompt")}</p>
            <div className="msg-buttons">
              <Button
                variant="primary"
                disabled={busy}
                onClick={() =>
                  void run(() =>
                    keyedAnswer(
                      actions.openGoogleReview,
                      "MessagesPanel.openGoogleReview",
                    )({ jobId }),
                  )
                }
              >
                {t("messaging.panel.googleButton")}
              </Button>
            </div>
          </div>
        ) : (
          <p className="msg-note msg-note--warn">{t("messaging.panel.googleNoLink")}</p>
        )
      ) : null}

      {busy ? (
        <p className="msg-muted" role="status">
          {t("messaging.panel.preparing")}
        </p>
      ) : null}
      {errors.length ? (
        <div className="msg-errors" role="alert">
          {errors.map((e) => (
            <p key={e}>{t(`messaging.errors.${e}`)}</p>
          ))}
        </div>
      ) : null}

      <h3 className="msg-panel__title">{t("messaging.panel.logTitle")}</h3>
      {panel.log.length === 0 ? (
        <p className="msg-muted">{t("messaging.panel.logEmpty")}</p>
      ) : (
        <ul className="msg-log">
          {panel.log.map((row, i) => (
            <li key={`${row.at}-${i}`}>
              <span>
                {row.kind === "template"
                  ? t("messaging.panel.logTemplate", { name: row.template_name ?? "" })
                  : row.kind === "rating_link"
                    ? t("messaging.panel.logRating")
                    : row.kind === "tracking_link"
                      ? t("messaging.panel.logTracking")
                      : t("messaging.panel.logGoogle")}
              </span>
              <span className="msg-log__by">
                {t("messaging.panel.logBy", { by: row.by, at: formats.dateTime(row.at) })}
              </span>
            </li>
          ))}
        </ul>
      )}

      <Dialog
        open={confirm !== null}
        title={t("messaging.panel.replaceTitle")}
        onClose={() => setConfirm(null)}
        footer={
          confirm ? (
            <div className="msg-buttons">
              <Button variant="ghost" onClick={() => setConfirm(null)}>
                {t("messaging.panel.replaceCancel")}
              </Button>
              <Button
                variant="primary"
                onClick={() => {
                  const go = confirm.go;
                  setConfirm(null);
                  void run(go);
                }}
              >
                {t("messaging.panel.replaceGo")}
              </Button>
            </div>
          ) : null
        }
      >
        {confirm ? <p>{confirm.text}</p> : null}
      </Dialog>

      <Dialog
        open={ready !== null}
        title={t("messaging.panel.previewTitle")}
        description={t("messaging.panel.previewHint")}
        onClose={() => setReady(null)}
        footer={
          ready ? (
            <div className="msg-buttons">
              <Button variant="ghost" onClick={() => setReady(null)}>
                {t("messaging.panel.close")}
              </Button>
              <a
                className="msg-wa"
                href={ready.url}
                target="_blank"
                rel="noopener noreferrer"
                onClick={() => setReady(null)}
              >
                {t("messaging.panel.openWhatsApp")}
              </a>
            </div>
          ) : null
        }
      >
        {ready ? (
          <>
            {ready.empty.length ? (
              <p className="msg-note msg-note--warn">
                {t("messaging.panel.emptyWarning", { parts: ready.empty.join(", ") })}
              </p>
            ) : null}
            <p className="msg-preview">{ready.text}</p>
          </>
        ) : null}
      </Dialog>
    </section>
  );
}
