import { t } from "@/core/i18n";
import type { Formats } from "@/core/regional/bound";
import { formatPhone } from "@/core/phone";
import { telHref } from "../dial";
import { type LocationKind, type SlipPayment } from "../model";
import { QrCode } from "./QrCode";

export interface SlipData {
  jobNumber: string;
  branchName: string;
  customerLabel: string;
  personName: string;
  holderName: string | null;
  /** Left out when the company switched contact sharing off (then officePhone is printed instead). */
  mobile: string | null;
  /** The company's contact sharing switch: when off, the slip gives the branch phone, never the customer's. */
  contactShared: boolean;
  officePhone: string | null;
  countryCode: string;
  address: { text: string; landmark: string | null; pinCode: string | null } | null;
  needs: string;
  locationKind: LocationKind;
  /** Opens the best known point: the address's exact point, else the link given at first entry. */
  locationLink: string | null;
  payment: SlipPayment;
  paidModes: string[];
  currency: string;
  driver: { kind: "app" | "external"; name: string } | null;
  /** "Do not pay the driver any extra charge": an outside driver, no delivery fee (DL-5906). */
  noExtraCharge?: boolean;
  /** The field app's page for this job, for a HomeDesk driver to scan. */
  appUrl: string | null;
  printedAt: Date;
}

/**
 * The paper slip that goes with a delivery (Ibrahim, 23 Nov). Big, black on white, 80 mm wide so
 * it suits a receipt printer and still prints cleanly on A4. It carries everything an external
 * driver without the app needs: who, the number, the address, whether to collect money and how
 * much, and how the location came. QR codes: directions (whenever the point is known) or a call to the customer, and the job in the HomeDesk app for staff drivers.
 */
export function DeliverySlip({ s, formats }: { s: SlipData; formats: Formats }) {
  const external = s.driver?.kind === "external";
  // However the location first came, once a point is known the slip sends the driver to it (DL-5407).
  const locKey = s.locationLink
    ? `loc_${s.locationKind === "map_link" ? "map_link" : "point"}_${external || !s.driver ? "paper" : "app"}`
    : s.locationKind === "map_link"
      ? s.contactShared
        ? "loc_none"
        : "loc_none_office"
      : s.contactShared
        ? `loc_${s.locationKind}`
        : `loc_${s.locationKind}_office`;
  const mobile = s.contactShared ? s.mobile : null;
  const leftQr = s.locationLink
    ? { value: s.locationLink, label: t("jobs.slip.qrDirections") }
    : mobile
      ? { value: telHref(mobile, s.countryCode), label: t("jobs.slip.qrCall") }
      : null;
  const rightQr = !external && s.appUrl ? { value: s.appUrl, label: t("jobs.slip.qrApp") } : null;
  const money = (n: number) => formats.money(n, s.currency);
  return (
    <article className="jobs-slip" aria-label={t("jobs.slip.title")}>
      <header className="jobs-slip__head">
        <span className="jobs-slip__number">{s.jobNumber}</span>
        <span className="jobs-slip__branch">{t("jobs.slip.branch", { branch: s.branchName })}</span>
      </header>

      <section className="jobs-slip__pay" data-kind={s.payment.kind}>
        {s.payment.kind === "paid" ? (
          <>
            <strong>{t("jobs.slip.paid")}</strong>
            <span>{t("jobs.slip.paidNote")}</span>
          </>
        ) : s.payment.kind === "collect" ? (
          <>
            <strong>{t("jobs.slip.collect", { amount: money(s.payment.balance) })}</strong>
            {s.payment.paid > 0 ? (
              <span>
                {t("jobs.slip.collectNote", {
                  total: money(s.payment.total),
                  paid: money(s.payment.paid),
                })}
              </span>
            ) : null}
          </>
        ) : s.payment.kind === "hidden" ? (
          <>
            <strong>{t("jobs.slip.amountHidden")}</strong>
            <span>{t("jobs.slip.amountHiddenNote")}</span>
          </>
        ) : (
          <>
            <strong>{t("jobs.slip.notEntered")}</strong>
            <span>{t("jobs.slip.notEnteredNote")}</span>
          </>
        )}
        {s.paidModes.length ? (
          <span>{t("jobs.slip.paidBy", { modes: s.paidModes.join(", ") })}</span>
        ) : null}
      </section>

      <dl className="jobs-slip__facts">
        <div>
          <dt>{s.customerLabel}</dt>
          <dd className="jobs-slip__big">{s.personName}</dd>
        </div>
        {s.holderName ? (
          <div>
            <dt>{t("jobs.slip.holder")}</dt>
            <dd>{s.holderName}</dd>
          </div>
        ) : null}
        {mobile ? (
          <div>
            <dt>{t("jobs.slip.mobile")}</dt>
            {/* In full even when the company hides numbers on screen: paper cannot call (DL-3471). */}
            <dd className="jobs-slip__big jobs-slip__mono">{formatPhone(mobile)}</dd>
          </div>
        ) : null}
        {!s.contactShared && s.officePhone ? (
          <div>
            <dt>{t("jobs.slip.office")}</dt>
            <dd className="jobs-slip__big jobs-slip__mono">{s.officePhone}</dd>
          </div>
        ) : null}
        {s.address ? (
          <div>
            <dt>{t("jobs.slip.address")}</dt>
            <dd>
              {s.address.text}
              {s.address.pinCode ? ` · ${s.address.pinCode}` : ""}
            </dd>
          </div>
        ) : null}
        {s.address?.landmark ? (
          <div>
            <dt>{t("jobs.slip.landmark")}</dt>
            <dd>{s.address.landmark}</dd>
          </div>
        ) : null}
        <div>
          <dt>{t("jobs.slip.locationTitle")}</dt>
          <dd>
            {/* How it came is only news while the point is not known. */}
            {s.locationLink && s.locationKind !== "map_link" ? null : (
              <>
                <strong>{t(`jobs.locationKind.${s.locationKind}`)}</strong>
                {". "}
              </>
            )}
            {t(`jobs.slip.${locKey}`)}
          </dd>
        </div>
        <div>
          <dt>{t("jobs.slip.needs")}</dt>
          <dd>{s.needs}</dd>
        </div>
      </dl>

      <p className="jobs-slip__driver">
        {s.driver
          ? t(external ? "jobs.slip.driverExternal" : "jobs.slip.driverApp", {
              name: s.driver.name,
            })
          : t("jobs.slip.driverNone")}
      </p>
      {s.noExtraCharge ? (
        <p className="jobs-slip__driver">
          <strong>{t("jobs.slip.extraCharge")}</strong>
        </p>
      ) : null}

      {leftQr || rightQr ? (
        <div className="jobs-slip__qrs">
          {leftQr ? (
            <figure>
              <QrCode value={leftQr.value} label={leftQr.label} />
              <figcaption>{leftQr.label}</figcaption>
            </figure>
          ) : null}
          {rightQr ? (
            <figure>
              <QrCode value={rightQr.value} label={rightQr.label} />
              <figcaption>{rightQr.label}</figcaption>
            </figure>
          ) : null}
        </div>
      ) : null}

      <footer className="jobs-slip__foot">
        <span>{t("jobs.slip.madeWith")}</span>
        <span suppressHydrationWarning>
          {t("jobs.slip.printedAt", { time: formats.dateTime(s.printedAt) })}
        </span>
      </footer>
    </article>
  );
}
