"use client";

import { t } from "@/core/i18n";
import { useFormats } from "@/core/regional/RegionalProvider";
import { describeVoucher, type VoucherGift } from "../model";
import "./vouchers.css";

/**
 * The vouchers a customer was given, as a welcome reward or for a late delivery, each with one tap
 * to tell them on WhatsApp (Phase 3 sections 7 and 8.3, DL-6419). Nothing is sent by itself.
 */
export function GiftList({
  gifts,
  currency,
  whatsApp,
}: {
  gifts: VoucherGift[];
  currency: string;
  /** Digits with the country code; null hides the message. */
  whatsApp: string | null;
}) {
  const formats = useFormats();
  const money = (n: number) => formats.money(n, currency);
  const message = (g: VoucherGift) =>
    [
      t("vouchers.gifts.message", {
        offer: describeVoucher(g, money, t),
        date: formats.date(g.valid_to),
      }),
      Number(g.min_invoice) > 0
        ? t("vouchers.gifts.minimum", { amount: money(Number(g.min_invoice)) })
        : "",
      g.code ? t("vouchers.gifts.useCode", { code: g.code }) : "",
    ]
      .filter(Boolean)
      .join(" ");
  return (
    <ul className="vch-list">
      {gifts.map((g, i) => (
        <li key={`${g.voucher_id}-${g.job_id}-${i}`} className="vch-row">
          <span>
            {g.name}
            <span className="vch-muted vch-block">
              {[
                t(`vouchers.gifts.reason.${g.reason}`, { job: g.job_number ?? "" }),
                describeVoucher(g, money, t),
                Number(g.min_invoice) > 0
                  ? t("vouchers.gifts.minimumShort", { amount: money(Number(g.min_invoice)) })
                  : "",
                g.code ? t("vouchers.gifts.code", { code: g.code }) : "",
                t("vouchers.gifts.until", { date: formats.date(g.valid_to) }),
              ]
                .filter(Boolean)
                .join(" · ")}
            </span>
          </span>
          {g.no_contact ? (
            <span className="vch-muted">{t("vouchers.gifts.noContact")}</span>
          ) : whatsApp ? (
            <a
              className="hd-btn hd-btn--secondary hd-btn--sm hd-focusable"
              href={`https://wa.me/${whatsApp}?text=${encodeURIComponent(message(g))}`}
              target="_blank"
              rel="noreferrer"
            >
              {t("vouchers.gifts.tell")}
            </a>
          ) : null}
        </li>
      ))}
    </ul>
  );
}

/** Customer 360: what this customer was given and can still use. */
export function GiftsCard(props: {
  gifts: VoucherGift[];
  currency: string;
  whatsApp: string | null;
}) {
  if (props.gifts.length === 0) return null;
  return (
    <section className="vch-panel" aria-label={t("vouchers.gifts.title")}>
      <h2 className="vch-title">{t("vouchers.gifts.title")}</h2>
      <GiftList {...props} />
    </section>
  );
}
