"use client";

import { useState } from "react";
import { Button } from "@/core/ui";

/**
 * Sends one decision to the server, then goes where the server says: back to the assistant, or to
 * the "not valid" screen. Only addresses the assistant registered are ever given back.
 */
export function DecisionButton({
  decision,
  requestId,
  label,
  primary = false,
}: {
  decision: "allow" | "deny";
  requestId: string | null;
  label: string;
  primary?: boolean;
}) {
  const [busy, setBusy] = useState(false);
  async function send() {
    setBusy(true);
    try {
      const res = await fetch("/api/oauth/authorize", {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({ decision, request_id: requestId }),
      });
      const out = (await res.json()) as { redirect?: string };
      if (out.redirect) {
        window.location.assign(out.redirect);
        return;
      }
    } catch {
      // fall through: the person can try again
    }
    setBusy(false);
  }
  return (
    <div className="aic-decision">
      <Button
        type="button"
        variant={primary ? "primary" : "secondary"}
        size="lg"
        fullWidth
        disabled={busy}
        onClick={send}
      >
        {label}
      </Button>
    </div>
  );
}
