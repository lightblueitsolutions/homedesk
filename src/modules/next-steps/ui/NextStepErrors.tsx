import { t } from "@/core/i18n";
import type { NextStepError } from "../model";

/** What is missing or refused, in plain words from the language file. */
export function NextStepErrors({
  errors,
  rule = false,
}: {
  errors: readonly NextStepError[];
  /** On the Owner's page nothing is answered: a save that did not arrive reads otherwise there. */
  rule?: boolean;
}) {
  if (!errors.length) return null;
  return (
    <div className="cmp-error" role="alert">
      {[...new Set(errors)].map((e) => (
        <p key={e}>
          {t(
            rule && (e === "failed" || e === "company_read_only")
              ? `nextSteps.ruleErrors.${e}`
              : `nextSteps.errors.${e}`,
          )}
        </p>
      ))}
    </div>
  );
}
