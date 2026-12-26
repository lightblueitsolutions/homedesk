"use client";

import { Input } from "@/core/ui";
import { t } from "@/core/i18n";
import { Field } from "@/modules/customers/components/Field";
import { parseAmount, type PanelMode } from "../model";

/** The modes an advance can be taken in: never Pay Later, points or a prepaid balance. */
export const advanceModes = (modes: PanelMode[]): PanelMode[] =>
  modes.filter(
    (m) => !["pay_later", "loyalty_points", "prepaid_balance"].includes(m.base_key ?? ""),
  );

/** An empty amount is fine (the advance comes later); anything typed must be a valid amount. */
export const advanceProblem = (amount: string): boolean =>
  amount.trim() !== "" && !parseAmount(amount);

/**
 * The advance taken while the request is written down (P1A-178, DL-5707): the amount and how it was
 * paid. It is optional, and is recorded on the order right after it is saved.
 */
export function AdvanceNow({
  modes,
  modeId,
  amount,
  onMode,
  onAmount,
}: {
  modes: PanelMode[];
  modeId: string;
  amount: string;
  onMode: (id: string) => void;
  onAmount: (v: string) => void;
}) {
  const bad = advanceProblem(amount);
  return (
    <>
      <Field
        label={t("money.timing.advanceNow")}
        hint={t("money.timing.advanceNowHint")}
        error={bad ? t("money.errors.amount_invalid") : undefined}
      >
        <Input
          value={amount}
          inputMode="decimal"
          mono
          maxLength={13}
          invalid={bad}
          autoComplete="off"
          onChange={(e) => onAmount(e.target.value.replace(/[^0-9.,]/g, ""))}
        />
      </Field>
      <div
        className="money-collect__modes"
        role="radiogroup"
        aria-label={t("money.timing.advanceMode")}
      >
        {modes.map((m) => (
          <button
            key={m.id}
            type="button"
            role="radio"
            aria-checked={modeId === m.id}
            className={`money-choice__option${modeId === m.id ? " is-on" : ""}`}
            onClick={() => onMode(m.id)}
          >
            {m.name}
          </button>
        ))}
      </div>
    </>
  );
}
