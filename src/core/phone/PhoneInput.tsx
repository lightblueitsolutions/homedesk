"use client";
// The one shared phone box (standard 12.4, DL-2647).
//
// The country code sits in front as a locked, greyed prefix, pre-set from the active location's
// country, else the company's. The person types only the national number. A small "Change country"
// control opens a searchable list for a number from another country. When editing, the code saved
// with the number is shown. The value given to onChange is always a +country number (or "" when
// empty); check it with isValidPhone before saving.
import {
  useCallback,
  useEffect,
  useId,
  useMemo,
  useRef,
  useState,
  type KeyboardEvent,
  type Ref,
} from "react";
import { t } from "@/core/i18n";
import { cleanCode, loadPhoneRules, phoneCountries, splitPhone, toE164 } from "./phone";
import "./phone.css";

export interface PhoneInputProps {
  /** The stored or typed number: a +country number, "" or (older data) national digits. */
  value: string;
  onChange: (value: string) => void;
  /** The location's, else the company's code, such as "+91". */
  defaultCode: string;
  id?: string;
  name?: string;
  invalid?: boolean;
  disabled?: boolean;
  required?: boolean;
  autoFocus?: boolean;
  placeholder?: string;
  /** For a box with no visible label. */
  "aria-label"?: string;
  "aria-describedby"?: string;
  /** Class for the number box itself; the design system input by default. */
  inputClassName?: string;
  /** A larger box for the field (phone) screens. */
  size?: "md" | "lg";
  onKeyDown?: (e: KeyboardEvent<HTMLInputElement>) => void;
  onBlur?: () => void;
  inputRef?: Ref<HTMLInputElement>;
  "data-testid"?: string;
}

function countryName(iso: string, names: Intl.DisplayNames | null): string {
  try {
    return names?.of(iso) ?? iso;
  } catch {
    return iso;
  }
}

export function PhoneInput({
  value,
  onChange,
  defaultCode,
  id,
  name,
  invalid,
  disabled,
  required,
  autoFocus,
  placeholder,
  inputClassName = "hd-input hd-focusable",
  size = "md",
  onKeyDown,
  onBlur,
  inputRef,
  ...aria
}: PhoneInputProps) {
  const autoId = useId();
  const inputId = id ?? `phone-${autoId}`;
  const listId = `${inputId}-countries`;
  const fallback = cleanCode(defaultCode);
  // A code chosen with "Change country" (or brought by a pasted number) wins while the number is
  // still being typed, so an unfinished foreign number never flips back to the company's code.
  const [chosen, setChosen] = useState<string | null>(null);
  const split = splitPhone(value, fallback, chosen);
  const code = value ? split.code || fallback : (chosen ?? fallback);
  const national = split.national;
  const [open, setOpen] = useState(false);
  const [search, setSearch] = useState("");
  const searchRef = useRef<HTMLInputElement>(null);
  // The number plans of all countries come once the page stands, or at the first touch (DL-6240).
  const [rules, setRules] = useState<"waiting" | "there" | "failed">(() =>
    phoneCountries().length ? "there" : "waiting",
  );
  const getRules = useCallback(
    () => void loadPhoneRules().then((ok) => setRules(ok ? "there" : "failed")),
    [],
  );
  useEffect(() => {
    const later = setTimeout(getRules, 1200);
    return () => clearTimeout(later);
  }, [getRules]);

  const names = useMemo(() => {
    if (!open) return null;
    try {
      return new Intl.DisplayNames(["en"], { type: "region" });
    } catch {
      return null;
    }
  }, [open]);

  const options = useMemo(() => {
    if (!open || rules !== "there") return [];
    const q = search.trim().toLowerCase().replace(/^\+/, "");
    return phoneCountries()
      .map((c) => ({ ...c, name: countryName(c.iso, names) }))
      .filter(
        (c) =>
          !q ||
          c.name.toLowerCase().includes(q) ||
          c.iso.toLowerCase() === q ||
          c.code.slice(1).startsWith(q),
      )
      .sort((a, b) => a.name.localeCompare(b.name));
  }, [open, rules, search, names]);

  function emit(nextCode: string, typed: string) {
    const digits = typed.replace(/\D/g, "");
    if (!digits) {
      onChange("");
      return;
    }
    // The box always has a country, so the typed digits are the national number: one trunk 0 is
    // dropped (not for Italy) and the code is put in front. The "number already has its code" rule
    // of toE164 is for free text only; here it could fire on a half-typed number.
    const cc = cleanCode(nextCode).slice(1);
    const national = cc !== "39" && digits.startsWith("0") ? digits.slice(1) : digits;
    onChange(cc && national ? `+${cc}${national}` : "");
  }

  function onType(text: string) {
    const trimmed = text.trim();
    // A whole number pasted with + or 00 brings its own country.
    if (trimmed.startsWith("+") || trimmed.replace(/[^0-9]/g, "").startsWith("00")) {
      const whole = toE164(trimmed, code);
      if (whole) {
        setChosen(splitPhone(whole, code).code);
        onChange(whole);
        return;
      }
    }
    emit(code, text);
  }

  function pick(next: string) {
    setChosen(next);
    setOpen(false);
    setSearch("");
    emit(next, national);
  }

  return (
    <div className={`phone-box${size === "lg" ? " phone-box--lg" : ""}`}>
      <div className="phone-box__row">
        <span
          className="phone-box__prefix"
          aria-label={t("core.phone.codeLabel", { code })}
          data-testid="phone-prefix"
        >
          {code || "+"}
        </span>
        <input
          ref={inputRef}
          id={inputId}
          name={name}
          className={`${inputClassName} phone-box__input${invalid ? " hd-input--invalid" : ""}`}
          type="tel"
          inputMode="tel"
          autoComplete="tel-national"
          value={national}
          maxLength={20}
          disabled={disabled}
          required={required}
          autoFocus={autoFocus}
          placeholder={placeholder}
          aria-invalid={invalid || undefined}
          aria-label={aria["aria-label"]}
          aria-describedby={aria["aria-describedby"]}
          data-testid={aria["data-testid"]}
          onChange={(e) => onType(e.target.value)}
          onKeyDown={onKeyDown}
          onFocus={getRules}
          onBlur={onBlur}
        />
      </div>
      {disabled ? null : (
        <button
          type="button"
          className="phone-box__change hd-focusable"
          aria-expanded={open}
          aria-controls={open ? listId : undefined}
          onClick={() => {
            getRules();
            setOpen((o) => !o);
            setSearch("");
            setTimeout(() => searchRef.current?.focus(), 0);
          }}
        >
          {open ? t("core.phone.closeCountries") : t("core.phone.changeCountry")}
        </button>
      )}
      {open ? (
        <div className="phone-box__panel" id={listId}>
          <input
            ref={searchRef}
            className="hd-input hd-focusable phone-box__search"
            type="search"
            value={search}
            placeholder={t("core.phone.searchCountry")}
            aria-label={t("core.phone.searchCountry")}
            onChange={(e) => setSearch(e.target.value)}
            onKeyDown={(e) => {
              if (e.key === "Escape") setOpen(false);
              if (e.key === "Enter" && options[0]) {
                e.preventDefault();
                pick(options[0].code);
              }
            }}
          />
          <ul className="phone-box__list" role="list">
            {options.map((c) => (
              <li key={c.iso}>
                <button
                  type="button"
                  className={`phone-box__option hd-focusable${c.code === code ? " is-current" : ""}`}
                  aria-current={c.code === code || undefined}
                  onClick={() => pick(c.code)}
                >
                  <span className="phone-box__option-name">{c.name}</span>
                  <span className="phone-box__option-code">{c.code}</span>
                </button>
              </li>
            ))}
            {options.length === 0 ? (
              <li className="phone-box__empty" role="status">
                {rules === "there"
                  ? t("core.phone.noCountry")
                  : rules === "failed"
                    ? t("core.errors.noAnswerRead")
                    : t("core.feel.loading")}
              </li>
            ) : null}
          </ul>
        </div>
      ) : null}
    </div>
  );
}
