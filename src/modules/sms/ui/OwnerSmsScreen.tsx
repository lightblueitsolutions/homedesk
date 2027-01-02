"use client";

import { Badge, PageHeader } from "@/core/ui";
import { t } from "@/core/i18n";
import { displayPhone, isPhoneMaskOn } from "@/core/phone";
import { isLow, maskMobile, type SmsCredits, type SmsMessage } from "../model";
import { EntryList } from "./EntryList";
import "./sms.css";
import { useFormats } from "@/core/regional/RegionalProvider";

/**
 * The Owner's SMS credits (section 3.2): balance, the 20% warning, "finished" at zero, the credit
 * ledger and the newest messages (codes always hidden). Read only: credits are added by LIGHT BLUE
 * IT SOLUTIONS (the super admin). Other staff never see these numbers.
 */
export function OwnerSmsScreen({
  credits,
  messages,
}: {
  credits: SmsCredits | null;
  messages: SmsMessage[];
}) {
  const formats = useFormats();
  return (
    <>
      <PageHeader title={t("sms.owner.title")} />
      <p className="sms-muted">{t("sms.owner.subtitle")}</p>
      {!credits ? (
        <p className="sms-muted">{t("sms.owner.ownerOnly")}</p>
      ) : (
        <div className="sms-panel">
          <dl className="sms-facts">
            <div>
              <dt>{t("sms.balance")}</dt>
              <dd>{formats.count(credits.balance)}</dd>
            </div>
            <div>
              <dt>{t("sms.lastTopUp")}</dt>
              <dd>{formats.count(credits.lastTopUp)}</dd>
            </div>
          </dl>
          {credits.balance === 0 ? (
            <p className="sms-alert" role="status">
              {t("sms.owner.finished")}
            </p>
          ) : isLow(credits.balance, credits.lastTopUp) ? (
            <p className="sms-alert" role="status">
              {t("sms.owner.low")}
            </p>
          ) : null}
          <p className="sms-muted">{t("sms.owner.howToTopUp")}</p>
          <h2 className="sms-panel__title">{t("sms.ledger.title")}</h2>
          <EntryList entries={credits.entries} />
        </div>
      )}
      {credits ? (
        <section className="sms-panel" aria-labelledby="sms-msgs-title">
          <h2 id="sms-msgs-title" className="sms-panel__title">
            {t("sms.messages.title")}
          </h2>
          {messages.length === 0 ? (
            <p className="sms-muted">{t("sms.messages.empty")}</p>
          ) : (
            <ul className="sms-list">
              {messages.map((m) => {
                const at = new Date(m.createdAt);
                return (
                  <li key={m.id} className="sms-row">
                    <div className="sms-row__main">
                      <span className="sms-row__title">
                        {t(`sms.events.${m.event}`)} ·{" "}
                        {m.toMobile === null
                          ? t("sms.messages.removed")
                          : isPhoneMaskOn()
                            ? displayPhone(m.toMobile)
                            : maskMobile(m.toMobile)}
                      </span>
                      <span>{m.bodyShown}</span>
                      <span className="sms-muted">
                        {`${formats.dateTime(at)} · `}
                        {t("sms.messages.credits", { count: m.credits })}
                      </span>
                    </div>
                    <Badge
                      tone={
                        m.status === "sent" ? "brand" : m.status === "failed" ? "danger" : "neutral"
                      }
                    >
                      {t(`sms.messages.status.${m.status}`)}
                    </Badge>
                  </li>
                );
              })}
            </ul>
          )}
        </section>
      ) : null}
    </>
  );
}
