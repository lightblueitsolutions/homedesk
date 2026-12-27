"use client";

import { useRouter } from "next/navigation";
import { useState } from "react";
import { answered, keyedAnswer } from "@/core/idempotency/keyed";
import { t } from "@/core/i18n";
import { ActionButton, Button, Dialog, SavedSignal, Toggle, isSavedNote } from "@/core/ui";
import {
  disconnectAi,
  setAiAssistantAccess,
  setMyAiAccess,
  setRoleAiAssistant,
  type AiResult,
} from "../server/actions";

const errorText = (r: AiResult) => (r.ok ? null : t(`aiAssistant.common.errors.${r.error}`));

/** One change, then the page reads again. Returns the error to show, if any. */
function useChange() {
  const router = useRouter();
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [note, setNote] = useState<string | null>(null);
  async function run(work: () => Promise<AiResult>, done?: string) {
    setBusy(true);
    setError(null);
    setNote(null);
    const r = await answered(work);
    setBusy(false);
    setError(errorText(r));
    if (r.ok) {
      if (done) setNote(done);
      router.refresh();
    }
  }
  return { busy, error, note, run };
}

function Messages({ error, note }: { error: string | null; note: string | null }) {
  return (
    <>
      {error ? (
        <p className="aia-status aia-error" role="alert">
          {error}
        </p>
      ) : null}
      {/* "Saved." is the green tick; other news stays in words. */}
      <SavedSignal
        show={isSavedNote(note ? { ok: true, text: note } : null)}
        message={note ?? undefined}
      />
      {note && !isSavedNote({ ok: true, text: note }) ? (
        <p className="aia-status aia-note" role="status">
          {note}
        </p>
      ) : null}
    </>
  );
}

/** Asks before a change that ends connections at once. */
function Confirm({
  open,
  text,
  confirmLabel,
  busy,
  onYes,
  onNo,
}: {
  open: boolean;
  text: string;
  confirmLabel: string;
  busy: boolean;
  onYes: () => void;
  onNo: () => void;
}) {
  return (
    <Dialog
      open={open}
      title={confirmLabel}
      description={text}
      onClose={onNo}
      footer={
        <div className="aia-row-actions">
          <Button variant="secondary" type="button" onClick={onNo}>
            {t("aiAssistant.connect.cancel")}
          </Button>
          <ActionButton
            busyLabel={t("core.feel.working")}
            doneLabel={false}
            variant="danger"
            type="button"
            disabled={busy}
            onAction={onYes}
          >
            {confirmLabel}
          </ActionButton>
        </div>
      }
    />
  );
}

/**
 * The three AI switches (§22.4 to §22.6). The company switch asks before Off, because Off ends
 * every connection in the company at once.
 */
export function AiSwitch({
  kind,
  roleId,
  checked,
  disabled,
  label,
  hint,
  confirmOff,
  testId,
}: {
  kind: "tenant" | "role" | "my";
  roleId?: string;
  checked: boolean;
  disabled?: boolean;
  label: string;
  hint?: string;
  confirmOff?: string;
  testId?: string;
}) {
  const { busy, error, note, run } = useChange();
  const [asking, setAsking] = useState(false);
  const save = (on: boolean) =>
    run(
      () =>
        kind === "tenant"
          ? keyedAnswer(setAiAssistantAccess, "AiSwitch.setAiAssistantAccess")(on)
          : kind === "role"
            ? keyedAnswer(setRoleAiAssistant, "AiSwitch.setRoleAiAssistant")(roleId, on)
            : keyedAnswer(setMyAiAccess, "AiSwitch.setMyAiAccess")(on),
      t("aiAssistant.common.saved"),
    );
  return (
    <div className="aia-stack" data-testid={testId}>
      <Toggle
        actsAtOnce={!(checked && confirmOff)}
        checked={checked}
        disabled={disabled || busy}
        label={label}
        hint={hint}
        onChange={(next) => (!next && confirmOff ? setAsking(true) : void save(next))}
      />
      <Messages error={error} note={note} />
      {confirmOff ? (
        <Confirm
          open={asking}
          text={confirmOff}
          confirmLabel={label}
          busy={busy}
          onNo={() => setAsking(false)}
          onYes={() => {
            setAsking(false);
            void save(false);
          }}
        />
      ) : null}
    </div>
  );
}

/** Disconnect one connection, or Disconnect all (one's own, or the company's). */
export function DisconnectButton({
  id,
  scope,
  label,
  confirm,
  variant = "danger",
}: {
  id?: string;
  scope?: "mine" | "all";
  label: string;
  confirm?: string;
  variant?: "danger" | "secondary";
}) {
  const { busy, error, run } = useChange();
  const [asking, setAsking] = useState(false);
  const go = () =>
    run(
      () => keyedAnswer(disconnectAi, "DisconnectButton.disconnectAi")(id ? { id } : { scope }),
      t("aiAssistant.common.disconnected"),
    );
  return (
    <>
      <ActionButton
        actsAtOnce={!confirm}
        busyLabel={t("core.feel.working")}
        doneLabel={false}
        variant={variant}
        size="sm"
        type="button"
        disabled={busy}
        onAction={() => (confirm ? setAsking(true) : go())}
      >
        {label}
      </ActionButton>
      {error ? (
        <span className="aia-error" role="alert">
          {error}
        </span>
      ) : null}
      {confirm ? (
        <Confirm
          open={asking}
          text={confirm}
          confirmLabel={label}
          busy={busy}
          onNo={() => setAsking(false)}
          onYes={() => {
            setAsking(false);
            void go();
          }}
        />
      ) : null}
    </>
  );
}

/** Copies the connect link. */
export function CopyLink({ value }: { value: string }) {
  const [said, setSaid] = useState<string | null>(null);
  async function copy() {
    try {
      await navigator.clipboard.writeText(value);
      setSaid(t("aiAssistant.mine.copied"));
    } catch {
      setSaid(t("aiAssistant.mine.copyFailed"));
    }
  }
  return (
    <>
      <ActionButton doneLabel={false} variant="secondary" type="button" onAction={() => copy()}>
        {t("aiAssistant.mine.copy")}
      </ActionButton>
      {said ? (
        <span className="aia-note" role="status">
          {said}
        </span>
      ) : null}
    </>
  );
}
