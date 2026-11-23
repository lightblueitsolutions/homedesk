import { t } from "@/core/i18n";
import { isKnownAssistantHost } from "../lib/oauth";
import { DecisionButton } from "./DecisionButton";
import "./ai-connector.css";

const CAN = ["read", "entry", "stage", "note"] as const;
const CANNOT = ["money", "cancel", "settings", "other"] as const;

/**
 * The body of the Allow screen. It leads with where the assistant returns (the one thing it
 * cannot choose), then the name it gave itself (review S3). Each button posts one decision, with
 * the id of the request shown, to the server; nothing else.
 */
export function ConsentScreen(
  props:
    | { mode: "ask"; clientName: string; host: string; requestId: string }
    | { mode: "blocked"; message: string; host: string; requestId: string | null },
) {
  if (props.mode === "blocked") {
    return (
      <div className="aic-consent">
        <p className="auth-help">{props.message}</p>
        <DecisionButton
          decision="deny"
          requestId={props.requestId}
          label={t("aiConnector.consent.back")}
        />
      </div>
    );
  }
  const known = isKnownAssistantHost(props.host);
  return (
    <div className="aic-consent">
      <p className="aic-asks">
        {t("aiConnector.consent.asks", { host: props.host })}
        <span className="aic-small">
          {t("aiConnector.consent.nameNote", { client: props.clientName })}
        </span>
      </p>
      {known ? null : (
        <p className="aic-warn" role="alert">
          {t("aiConnector.consent.unknownHost", { host: props.host })}
        </p>
      )}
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
        <DecisionButton
          decision="deny"
          requestId={props.requestId}
          label={t("aiConnector.consent.cancel")}
        />
        <DecisionButton
          decision="allow"
          requestId={props.requestId}
          label={t("aiConnector.consent.allow")}
          primary
        />
      </div>
    </div>
  );
}
