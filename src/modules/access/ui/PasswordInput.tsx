"use client";

import { useState } from "react";
import { Eye, EyeOff } from "lucide-react";
import { Input } from "@/core/ui";
import { t } from "@/core/i18n";

/** Password field with a show/hide button. Only what is typed now is shown; stored passwords never are. */
export function PasswordInput({
  id,
  value,
  onChange,
  autoComplete,
  invalid,
}: {
  id: string;
  value: string;
  onChange: (v: string) => void;
  autoComplete: "current-password" | "new-password";
  invalid?: boolean;
}) {
  const [shown, setShown] = useState(false);
  return (
    <div className="auth-password">
      <Input
        id={id}
        name={id}
        type={shown ? "text" : "password"}
        value={value}
        onChange={(e) => onChange(e.target.value)}
        autoComplete={autoComplete}
        autoCapitalize="none"
        autoCorrect="off"
        spellCheck={false}
        maxLength={200}
        invalid={invalid}
        required
      />
      <button
        type="button"
        className="auth-password__toggle"
        aria-label={shown ? t("access.signIn.hidePassword") : t("access.signIn.showPassword")}
        aria-pressed={shown}
        onClick={() => setShown((s) => !s)}
      >
        {shown ? <EyeOff size={20} aria-hidden="true" /> : <Eye size={20} aria-hidden="true" />}
      </button>
    </div>
  );
}
