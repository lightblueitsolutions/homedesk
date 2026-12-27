"use client";

import { useRouter } from "next/navigation";
import { useState } from "react";
import { ActionButton } from "@/core/ui";
import { t } from "@/core/i18n";
import { keyed, type WithKey } from "@/core/idempotency/keyed";
import {
  whatsAppLink,
  type MessageEvent,
  type ReadyMessage,
  type RecurringErrorKey,
  type RecurringResult,
} from "../model";
import { RecurringErrors } from "./parts";

export type OpenMessage = WithKey<
  (
    about: { itemId?: string; planId?: string },
    event: MessageEvent,
  ) => Promise<RecurringResult<ReadyMessage>>
>;

/**
 * One tap opens WhatsApp with the company's ready text (Phase 1 section 14). A person sends it;
 * HomeDesk never does. The window opens inside the tap, so the browser does not block it.
 */
export function MessageButton({
  about,
  event,
  open,
}: {
  about: { itemId?: string; planId?: string };
  event: MessageEvent;
  open: OpenMessage;
}) {
  const router = useRouter();
  const [errors, setErrors] = useState<RecurringErrorKey[]>([]);
  const [note, setNote] = useState<"blocked" | "opened" | null>(null);
  const run = async () => {
    setErrors([]);
    setNote(null);
    const tab = window.open("", "_blank");
    const r = await keyed(open, "MessageButton.open")(about, event).catch(
      () => ({ ok: false, errors: ["failed"] }) as const,
    );
    if (!r.ok) {
      tab?.close();
      return setErrors([...r.errors]);
    }
    if (!tab) return setNote("blocked");
    tab.opener = null;
    tab.location.href = whatsAppLink(r.data);
    setNote("opened");
    router.refresh();
  };
  return (
    <div className="rec-stack">
      <div className="cmp-actions cmp-actions--start">
        <ActionButton
          variant="secondary"
          busyLabel={t("core.feel.working")}
          doneLabel={false}
          onAction={run}
        >
          {t(`recurring.message.${event}`)}
        </ActionButton>
      </div>
      <p className="cmp-muted" role={note ? "status" : undefined}>
        {t(`recurring.message.${note ?? "hint"}`)}
      </p>
      <RecurringErrors errors={errors} />
    </div>
  );
}
