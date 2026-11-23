import { t } from "@/core/i18n";
import { DecisionButton } from "./DecisionButton";
import "./ai-connector.css";

const CAN = ["read", "entry", "stage", "note"] as const;
const CANNOT = ["money", "cancel", "settings", "other"] as const;

/** The body of the Allow screen. Each button posts one decision to the server; nothing else. */
export function ConsentScreen(
  props:
    | { mode: "ask"; clientName: string; host: string }
    | { mode: "blocked"; message: string; host: string },
) {
  if (props.mode === "blocked") {
    return (
      <div className="aic-consent">
        <p className="auth-help">{props.message}</p>
        <DecisionButton decision="deny" label={t("aiConnector.consent.back")} />
      </div>
    );
  }
  return (
    <div className="aic-consent">
      <p className="aic-asks">
        {t("aiConnector.consent.asks", { client: props.clientName })}
        <span className="aic-small">{t("aiConnector.consent.nameNote")}</span>
      </p>
      <section aria-labelledby="aic-can">
        <h2 id="aic-can" className="aic-h">
          {t("aiConnector.consent.canTitle")}
        </h2>
        <ul className="aic-list aic-list--yes">
          {CAN.map((k) => (
            <li key={k}>{t(`aiConnector.consent.can.${k}`)}</li>
          ))}
        </ul>
      </section>
      <section aria-labelledby="aic-cannot">
        <h2 id="aic-cannot" className="aic-h">
          {t("aiConnector.consent.cannotTitle")}
        </h2>
        <ul className="aic-list aic-list--no">
          {CANNOT.map((k) => (
            <li key={k}>{t(`aiConnector.consent.cannot.${k}`)}</li>
          ))}
        </ul>
      </section>
      <p className="aic-small">{t("aiConnector.consent.logNote")}</p>
      <p className="aic-small">{t("aiConnector.consent.returnsTo", { host: props.host })}</p>
      <div className="aic-actions">
        <DecisionButton decision="deny" label={t("aiConnector.consent.cancel")} />
        <DecisionButton decision="allow" label={t("aiConnector.consent.allow")} primary />
      </div>
    </div>
  );
}
