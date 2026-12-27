import { t } from "@/core/i18n";
import { Card } from "@/core/ui";

/** Each thing the AI can do today (server/tools.ts), with a question a person could type. */
export const CAN = {
  today_board: "today",
  list_orders: "orders",
  get_order: "order",
  find_customers: "customers",
  list_leads: "leads",
  add_customer_note: "note",
} as const;

/**
 * Examples of use, and what it cannot do yet. The standard's own line, "can see and do what you
 * can", stays at the foot of the page; this says which part of that works today (DL-6412).
 */
export function AiCanDo() {
  return (
    <Card title={t("aiAssistant.can.title")} subtitle={t("aiAssistant.can.subtitle")}>
      <div className="aia-stack">
        <ul className="aia-steps">
          {Object.values(CAN).map((k) => (
            <li key={k}>
              <strong>{t(`aiAssistant.can.${k}`)}</strong> {t(`aiAssistant.can.${k}Ask`)}
            </li>
          ))}
        </ul>
        <p className="aia-note">{t("aiAssistant.can.not")}</p>
      </div>
    </Card>
  );
}
