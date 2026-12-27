"use client";

import { ActionButton, Button, Input } from "@/core/ui";
import { t } from "@/core/i18n";
import { Field } from "@/modules/customers/components/Field";
import { parseAmount } from "../model";

/** An amount box: numbers only, at most 2 decimals; the database checks it again. */
export function AmountField({
  value,
  onChange,
  label,
}: {
  value: string;
  onChange: (v: string) => void;
  label?: string;
}) {
  const bad = value.trim() !== "" && !parseAmount(value);
  return (
    <Field
      label={label ?? t("money.common.amount")}
      required
      error={bad ? t("money.errors.amount_invalid") : undefined}
    >
      <Input
        value={value}
        inputMode="decimal"
        mono
        maxLength={13}
        invalid={bad}
        onChange={(e) => onChange(e.target.value.replace(/[^0-9.,]/g, ""))}
        autoComplete="off"
      />
    </Field>
  );
}

/** Up or down, as two big buttons (never a checkbox). */
export function DirectionField({
  value,
  onChange,
}: {
  value: "plus" | "minus";
  onChange: (v: "plus" | "minus") => void;
}) {
  return (
    <div className="money-choice" role="radiogroup" aria-label={t("money.common.direction")}>
      {(["minus", "plus"] as const).map((d) => (
        <button
          key={d}
          type="button"
          role="radio"
          aria-checked={value === d}
          className={`money-choice__option${value === d ? " is-on" : ""}`}
          onClick={() => onChange(d)}
        >
          {t(`money.common.${d}`)}
        </button>
      ))}
    </div>
  );
}

/** The two buttons at the foot of a money window: back, and the save of its form. */
export function MoneyDialogFooter({
  busy,
  onClose,
  label,
  form,
}: {
  busy: boolean;
  onClose: () => void;
  label: string;
  form: string;
}) {
  return (
    <div className="money-actions money-actions--end">
      <Button variant="ghost" onClick={onClose} disabled={busy}>
        {t("money.common.back")}
      </Button>
      <ActionButton type="submit" form={form} variant="primary" busy={busy} doneLabel={false}>
        {label}
      </ActionButton>
    </div>
  );
}
