"use client";

import { useId } from "react";
import { t } from "@/core/i18n";
import "./toggle.css";

export interface ToggleProps {
  checked: boolean;
  onChange: (next: boolean) => void;
  /** Visible label, shown on the left. Omit only for row toggles that carry `ariaLabel`. */
  label?: string;
  hint?: string;
  ariaLabel?: string;
  disabled?: boolean;
  name?: string;
  /** A stable key for repeated taps, used by the money modules later. Not used for display. */
  id?: string;
  /**
   * The words shown beside the switch, on first. Default "On" / "Off"; pass Yes / No (or the
   * screen's own pair) where that reads better.
   */
  stateWords?: readonly [on: string, off: string];
  /** Hide the state word (row selection in a table, where the row itself shows the state). */
  compact?: boolean;
  /**
   * "Some": part of what this switch covers is on (standard 6.3's partly ticked state, Ibrahim's
   * answer 4 of 12 Dec). Shown as a half-way thumb with the word "Some"; the word is also in the
   * switch's name so screen readers hear it. Tapping a "Some" switch turns everything on.
   */
  mixed?: boolean;
  /**
   * Set it on a switch that ends access or sign-in protection, or puts money on an order: a press
   * made before the page is ready is then not kept and given later (DL-5936).
   */
  actsAtOnce?: boolean;
}

/**
 * The only on/off control in HomeDesk. Renders role="switch"; there is no checkbox anywhere.
 * Looks like a phone switch: slid left and light grey is off, slid right and HomeDesk green is on,
 * with the word (On / Off, or Yes / No) beside it so nobody has to read the colour (Ibrahim, 23 Nov).
 */
export function Toggle({
  checked,
  onChange,
  label,
  hint,
  ariaLabel,
  disabled,
  name,
  id,
  stateWords,
  compact,
  mixed,
  actsAtOnce,
}: ToggleProps) {
  const auto = useId();
  const labelId = `${id ?? auto}-label`;
  const hintId = `${id ?? auto}-hint`;
  const [onWord, offWord] = stateWords ?? [t("core.toggle.on"), t("core.toggle.off")];
  const some = Boolean(mixed) && !checked;
  const word = some ? t("core.toggle.some") : checked ? onWord : offWord;
  const sw = (
    <button
      type="button"
      role="switch"
      id={id ?? auto}
      aria-checked={checked}
      aria-labelledby={label ? (some ? `${labelId} ${id ?? auto}-some` : labelId) : undefined}
      aria-label={label ? undefined : some && ariaLabel ? `${ariaLabel}, ${word}` : ariaLabel}
      aria-describedby={hint ? hintId : undefined}
      disabled={disabled}
      className="hd-toggle hd-focusable"
      data-acts-at-once={actsAtOnce ? "" : undefined}
      data-state={some ? "mixed" : checked ? "on" : "off"}
      onClick={() => onChange(some ? true : !checked)}
    >
      {some && label ? (
        <span id={`${id ?? auto}-some`} className="hd-toggle__sr">
          {word}
        </span>
      ) : null}
      {compact ? (
        <span className="hd-toggle__sr">{word}</span>
      ) : (
        <span className="hd-toggle__state" aria-hidden="true">
          {word}
        </span>
      )}
      <span className="hd-toggle__track" aria-hidden="true">
        <span className="hd-toggle__thumb" />
      </span>
    </button>
  );
  if (!label) {
    return (
      <>
        {sw}
        {name ? <input type="hidden" name={name} value={checked ? "on" : "off"} /> : null}
      </>
    );
  }
  return (
    <div className="hd-toggle-row" data-disabled={disabled ? "true" : undefined}>
      <div className="hd-toggle-row__text">
        <span id={labelId} className="hd-toggle-row__label">
          {label}
        </span>
        {hint ? (
          <span id={hintId} className="hd-toggle-row__hint">
            {hint}
          </span>
        ) : null}
      </div>
      {sw}
      {name ? <input type="hidden" name={name} value={checked ? "on" : "off"} /> : null}
    </div>
  );
}

export interface ToggleListItem {
  id: string;
  label: string;
  hint?: string;
  checked: boolean;
  disabled?: boolean;
}

/** Choose several from a list: one toggle row each, with "Turn all on" and "Turn all off" above. */
export function ToggleList({
  items,
  onChange,
  onSetAll,
  showBulk = true,
}: {
  items: ToggleListItem[];
  onChange: (id: string, next: boolean) => void;
  onSetAll?: (next: boolean) => void;
  showBulk?: boolean;
}) {
  const setAll = (next: boolean) => {
    if (onSetAll) onSetAll(next);
    else items.forEach((i) => !i.disabled && i.checked !== next && onChange(i.id, next));
  };
  return (
    <div className="hd-toggle-list">
      {showBulk ? (
        <div className="hd-toggle-list__bulk">
          <button
            type="button"
            className="hd-toggle-list__link hd-focusable"
            onClick={() => setAll(true)}
          >
            {t("core.toggle.turnAllOn")}
          </button>
          <button
            type="button"
            className="hd-toggle-list__link hd-focusable"
            onClick={() => setAll(false)}
          >
            {t("core.toggle.turnAllOff")}
          </button>
        </div>
      ) : null}
      <div role="group" className="hd-toggle-list__rows">
        {items.map((i) => (
          <Toggle
            key={i.id}
            id={`tl-${i.id}`}
            label={i.label}
            hint={i.hint}
            checked={i.checked}
            disabled={i.disabled}
            onChange={(next) => onChange(i.id, next)}
          />
        ))}
      </div>
    </div>
  );
}

/** A toggle at the start of a table row. `rowLabel` names the row for screen readers. */
export function RowToggle({
  checked,
  onChange,
  rowLabel,
  disabled,
}: {
  checked: boolean;
  onChange: (next: boolean) => void;
  rowLabel: string;
  disabled?: boolean;
}) {
  return (
    <Toggle
      checked={checked}
      onChange={onChange}
      ariaLabel={`${t("core.toggle.selectRow")}: ${rowLabel}`}
      disabled={disabled}
    />
  );
}

/** The "Select all" toggle for a table header. */
export function SelectAllToggle({
  checked,
  onChange,
}: {
  checked: boolean;
  onChange: (next: boolean) => void;
}) {
  return (
    <Toggle checked={checked} onChange={onChange} ariaLabel={t("core.toggle.selectAll")} compact />
  );
}
