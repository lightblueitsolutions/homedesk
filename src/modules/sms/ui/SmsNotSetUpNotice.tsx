import { t } from "@/core/i18n";
import { Card } from "@/core/ui";

/**
 * Shown while no text message provider is set up on the server (audit FEAT-03, DL-5325): says
 * plainly which features stay off, so a Settings page never promises a text that cannot be sent.
 */
export function SmsNotSetUpNotice({ where }: { where: "sms" | "booking" }) {
  return (
    <Card title={t("sms.notSetUp.title")}>
      <p role="note">{t(where === "booking" ? "sms.notSetUp.booking" : "sms.notSetUp.text")}</p>
    </Card>
  );
}
