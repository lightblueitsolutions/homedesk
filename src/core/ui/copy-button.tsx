"use client";

import { useEffect, useRef, useState } from "react";
import { Copy } from "lucide-react";
import { t } from "@/core/i18n";
import { ActionButton } from "./action-button";
import { toast } from "./toast";

/** How long the button reads "Copied". */
const COPIED_MS = 2_000;

/** A small button that copies one value, such as an ID that support asks for. */
export function CopyButton({ value, what }: { value: string; what: string }) {
  const [copied, setCopied] = useState(false);
  const timer = useRef<number | undefined>(undefined);
  useEffect(() => () => window.clearTimeout(timer.current), []);
  const copy = async () => {
    try {
      await navigator.clipboard.writeText(value);
    } catch {
      toast.error(t("core.copy.failed"));
      return;
    }
    setCopied(true);
    window.clearTimeout(timer.current);
    timer.current = window.setTimeout(() => setCopied(false), COPIED_MS);
  };
  const name = t(copied ? "core.copy.copiedWhat" : "core.copy.copyWhat", { what });
  return (
    <ActionButton
      busyLabel={t("core.feel.working")}
      doneLabel={false}
      variant="ghost"
      size="sm"
      type="button"
      icon={<Copy size={14} />}
      title={name}
      aria-label={name}
      onAction={copy}
    >
      {t(copied ? "core.copy.copied" : "core.copy.copy")}
    </ActionButton>
  );
}
