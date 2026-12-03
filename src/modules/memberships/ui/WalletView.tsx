import Image from "next/image";
import { t } from "@/core/i18n";
import { formatMoney } from "@/modules/money/model";
import { formatPoints } from "@/modules/loyalty/model";
import type { WalletPage } from "../model";
import "./memberships.css";

const day = (d: string) =>
  new Intl.DateTimeFormat("en-IN", {
    day: "numeric",
    month: "long",
    year: "numeric",
    timeZone: "UTC",
  }).format(new Date(`${d.slice(0, 10)}T00:00:00Z`));

/**
 * The customer's read-only wallet page (section 6.3), reached by a 7-day link the shop sent. Shows
 * only the customer's first name and what they hold with this company; nothing can be changed.
 */
export function WalletView({ page }: { page: WalletPage }) {
  if (page.state !== "ok")
    return (
      <main className="mbr-wallet">
        <div className="mbr-wallet__card">
          <p role="status">{t(`memberships.wallet.${page.state}`)}</p>
        </div>
      </main>
    );
  const cur = page.currency ?? "INR";
  return (
    <main className="mbr-wallet">
      <div className="mbr-wallet__card">
        <p className="mbr-wallet__brand">{page.company}</p>
        <h1 className="mbr-title">
          {page.name
            ? t("memberships.wallet.hello", { name: page.name })
            : t("memberships.wallet.title")}
        </h1>
        <dl className="mbr-facts">
          {page.points ? (
            <div>
              <dt>{t("memberships.wallet.points")}</dt>
              <dd>{formatPoints(page.points.available)}</dd>
            </div>
          ) : null}
          <div>
            <dt>{t("memberships.wallet.prepaid")}</dt>
            <dd>{formatMoney(page.prepaid_balance, cur)}</dd>
          </div>
          {page.pay_later ? (
            <div>
              <dt>{t("memberships.wallet.payLater")}</dt>
              <dd>
                {page.pay_later.limit !== null
                  ? t("memberships.wallet.owedOf", {
                      owed: formatMoney(page.pay_later.owed, cur),
                      limit: formatMoney(page.pay_later.limit, cur),
                    })
                  : formatMoney(page.pay_later.owed, cur)}
              </dd>
            </div>
          ) : null}
          {page.free_delivery_until ? (
            <div>
              <dt>{t("memberships.wallet.freeDelivery")}</dt>
              <dd>{t("memberships.wallet.until", { date: day(page.free_delivery_until) })}</dd>
            </div>
          ) : null}
        </dl>
        {page.points && page.points.batches.some((b) => b.expires_on) ? (
          <section className="mbr-form" aria-labelledby="mbr-w-exp">
            <h2 id="mbr-w-exp" className="mbr-title">
              {t("memberships.wallet.expiring")}
            </h2>
            <ul className="mbr-list">
              {page.points.batches
                .filter((b) => b.expires_on)
                .slice(0, 5)
                .map((b, i) => (
                  <li key={i} className="mbr-row">
                    <span>{formatPoints(b.points)}</span>
                    <span className="mbr-muted">
                      {t("memberships.wallet.until", { date: day(b.expires_on as string) })}
                    </span>
                  </li>
                ))}
            </ul>
          </section>
        ) : null}
        {page.memberships.length ? (
          <section className="mbr-form" aria-labelledby="mbr-w-mem">
            <h2 id="mbr-w-mem" className="mbr-title">
              {t("memberships.wallet.memberships")}
            </h2>
            <ul className="mbr-list">
              {page.memberships.map((m, i) => (
                <li key={i} className="mbr-item">
                  <strong>{m.name}</strong>
                  <p className="mbr-muted">
                    {[
                      m.visits_left !== null
                        ? t("memberships.common.visitsLeft", { n: String(m.visits_left) })
                        : null,
                      m.prepaid_left !== null
                        ? t("memberships.wallet.balanceLeft", {
                            amount: formatMoney(m.prepaid_left, cur),
                          })
                        : null,
                      t("memberships.wallet.until", { date: day(m.ends_on) }),
                    ]
                      .filter(Boolean)
                      .join(" · ")}
                  </p>
                </li>
              ))}
            </ul>
          </section>
        ) : null}
        <p className="mbr-muted">
          {t("memberships.wallet.linkUntil", { date: day(page.expires_at) })}
        </p>
        <p className="mbr-wallet__foot">
          <Image src="/brand/homedesk-mark.svg" alt="" width={16} height={16} />{" "}
          {t("messaging.rate.poweredBy")}
        </p>
      </div>
    </main>
  );
}
