"use client";
import { answered, keyedAnswer } from "@/core/idempotency/keyed";
import type { WithKey } from "@/core/idempotency/keyed";

import { useState, useTransition } from "react";
import { t } from "@/core/i18n";
import {
  Badge,
  Button,
  Card,
  Dialog,
  Field,
  Icon,
  Input,
  PageHeader,
  SavedSignal,
  Toggle,
  isSavedNote,
} from "@/core/ui";
import type { ActionResult } from "./actions";
import {
  type PaymentMode,
  NAME_MAX,
  REASON_MAX,
  canChangeCashLike,
  canDelete,
  canRename,
  isLoyaltyMode,
  isPayLaterMode,
  nameError,
  normaliseName,
  sortModes,
} from "./model";
import "./payment-modes.css";

/** Server actions bound to the signed-in user. Each one checks the permission itself. */
export interface PaymentModeScreenActions {
  add: WithKey<(input: { name: string; isCashLike: boolean }) => Promise<ActionResult>>;
  setActive: WithKey<(input: { id: string; isActive: boolean }) => Promise<ActionResult>>;
  setCashLike: WithKey<(input: { id: string; isCashLike: boolean }) => Promise<ActionResult>>;
  rename: WithKey<(input: { id: string; name: string }) => Promise<ActionResult>>;
  remove: WithKey<(input: { id: string; reason: string }) => Promise<ActionResult>>;
  /** Reads the list again after a change. */
  reload: () => Promise<PaymentMode[]>;
}

type DialogState =
  | { kind: "none" }
  | { kind: "add"; name: string; isCashLike: boolean; error?: string }
  | { kind: "rename"; mode: PaymentMode; name: string; error?: string }
  | { kind: "delete"; mode: PaymentMode; reason: string; error?: string };

export function modeLabel(m: PaymentMode): string {
  return m.baseKey ? t(`paymentModes.builtIn.${m.baseKey}`) : m.name;
}

/**
 * A toggle whose reason for being fixed stays readable: the faded, disabled row carries only the
 * label, and the reason ("Available in a later update") is shown beneath at full contrast.
 */
function ModeToggle({
  note,
  hint,
  disabled,
  ...props
}: {
  id: string;
  label: string;
  hint: string;
  note?: string;
  checked: boolean;
  disabled: boolean;
  onChange: (next: boolean) => void;
}) {
  return (
    <div className="pm-control">
      <Toggle {...props} hint={disabled ? undefined : hint} disabled={disabled} />
      {note ? <p className="pm-control__note">{note}</p> : null}
    </div>
  );
}

const errorText = (r: ActionResult) => (r.ok ? "" : t(`paymentModes.error.${r.errorKey}`));

export function PaymentModesScreen({
  initialModes,
  canManage,
  actions,
}: {
  initialModes: PaymentMode[];
  canManage: boolean;
  actions: PaymentModeScreenActions;
}) {
  const [modes, setModes] = useState(() => sortModes(initialModes));
  const [dialog, setDialog] = useState<DialogState>({ kind: "none" });
  const [notice, setNotice] = useState<{ tone: "ok" | "error"; text: string } | null>(null);
  const [pending, startTransition] = useTransition();

  /** Runs one action; on success reloads the list, on refusal shows why. */
  function submit(call: () => Promise<ActionResult>, onError?: (text: string) => void) {
    startTransition(async () => {
      const result = await answered(call);
      if (result.ok) {
        // Saved: a list that cannot be read again just now stays as it was.
        const next = await actions.reload().catch(() => null);
        if (next) setModes(sortModes(next));
        setDialog({ kind: "none" });
        setNotice({ tone: "ok", text: t("paymentModes.saved") });
      } else if (onError) {
        onError(errorText(result));
      } else {
        setNotice({ tone: "error", text: errorText(result) });
      }
    });
  }

  const closeDialog = () => setDialog({ kind: "none" });

  return (
    <div className="app-stack pm-screen">
      <PageHeader
        title={t("paymentModes.screen.title")}
        breadcrumbs={[t("paymentModes.screen.breadcrumb"), t("paymentModes.screen.title")]}
        actions={
          canManage ? (
            <Button
              variant="primary"
              icon={<Icon name="plus" size={16} />}
              disabled={pending}
              onClick={() => setDialog({ kind: "add", name: "", isCashLike: false })}
            >
              {t("paymentModes.screen.add")}
            </Button>
          ) : undefined
        }
      />
      <p className="pm-intro">{t("paymentModes.screen.intro")}</p>

      <SavedSignal
        show={isSavedNote(notice ? { ok: notice.tone === "ok", text: notice.text } : null)}
        message={notice?.text}
      />
      {notice && !isSavedNote({ ok: notice.tone === "ok", text: notice.text }) ? (
        <p
          className="pm-notice"
          data-tone={notice.tone}
          role={notice.tone === "error" ? "alert" : "status"}
        >
          {notice.text}
        </p>
      ) : null}

      <Card flush>
        {modes.length === 0 ? (
          <p className="app-empty">{t("paymentModes.screen.empty")}</p>
        ) : (
          <ul className="pm-list" aria-label={t("paymentModes.screen.title")}>
            {modes.map((m) => {
              const label = modeLabel(m);
              const cashNote = m.isBuiltIn
                ? t("paymentModes.field.cashLikeFixedBuiltIn")
                : m.isUsed
                  ? t("paymentModes.field.cashLikeFixedUsed")
                  : undefined;
              return (
                <li key={m.id} className="pm-row" data-mode-id={m.id}>
                  <div className="pm-row__head">
                    <span className="pm-row__name">{label}</span>
                    <span className="pm-row__badges">
                      {m.isBuiltIn ? (
                        <Badge tone="neutral" dot={false}>
                          {t("paymentModes.badge.builtIn")}
                        </Badge>
                      ) : null}
                      {m.isCashLike ? (
                        <Badge tone="brand" glyph={<Icon name="wallet" size={12} />}>
                          {t("paymentModes.badge.cashLike")}
                        </Badge>
                      ) : null}
                      {m.isUsed ? (
                        <Badge tone="info" glyph={<Icon name="receipt" size={12} />}>
                          {t("paymentModes.badge.inUse")}
                        </Badge>
                      ) : null}
                      {m.isLocked ? (
                        <Badge tone="warn" glyph={<Icon name="clock" size={12} />}>
                          {t("paymentModes.badge.later")}
                        </Badge>
                      ) : !m.isActive ? (
                        <Badge tone="neutral">{t("paymentModes.badge.off")}</Badge>
                      ) : null}
                    </span>
                  </div>
                  <div className="pm-row__controls">
                    <ModeToggle
                      id={`pm-active-${m.id}`}
                      label={t("paymentModes.field.active")}
                      hint={t("paymentModes.field.activeHint")}
                      note={
                        m.isLocked
                          ? t("paymentModes.field.lockedHint")
                          : isPayLaterMode(m)
                            ? t("paymentModes.field.payLaterHint")
                            : isLoyaltyMode(m)
                              ? t("paymentModes.field.loyaltyHint")
                              : undefined
                      }
                      checked={m.isActive}
                      disabled={
                        !canManage || pending || m.isLocked || isPayLaterMode(m) || isLoyaltyMode(m)
                      }
                      onChange={(next) =>
                        submit(() =>
                          keyedAnswer(
                            actions.setActive,
                            "PaymentModesScreen.setActive",
                          )({ id: m.id, isActive: next }),
                        )
                      }
                    />
                    <ModeToggle
                      id={`pm-cash-${m.id}`}
                      label={t("paymentModes.field.cashLike")}
                      hint={t("paymentModes.field.cashLikeHint")}
                      note={cashNote}
                      checked={m.isCashLike}
                      disabled={!canManage || pending || !canChangeCashLike(m)}
                      onChange={(next) =>
                        submit(() =>
                          keyedAnswer(
                            actions.setCashLike,
                            "PaymentModesScreen.setCashLike",
                          )({ id: m.id, isCashLike: next }),
                        )
                      }
                    />
                  </div>
                  {canManage && (canRename(m) || canDelete(m)) ? (
                    <div className="pm-row__actions">
                      {canRename(m) ? (
                        <Button
                          variant="secondary"
                          size="sm"
                          disabled={pending}
                          title={t("paymentModes.action.renameOf", { name: label })}
                          onClick={() => setDialog({ kind: "rename", mode: m, name: m.name })}
                        >
                          {t("paymentModes.action.rename")}
                        </Button>
                      ) : null}
                      {canDelete(m) ? (
                        <Button
                          variant="danger"
                          size="sm"
                          disabled={pending}
                          title={t("paymentModes.action.deleteOf", { name: label })}
                          onClick={() => setDialog({ kind: "delete", mode: m, reason: "" })}
                        >
                          {t("paymentModes.action.delete")}
                        </Button>
                      ) : null}
                    </div>
                  ) : null}
                </li>
              );
            })}
          </ul>
        )}
      </Card>

      {dialog.kind === "add" ? (
        <Dialog
          open
          title={t("paymentModes.dialog.addTitle")}
          onClose={closeDialog}
          footer={
            <>
              <Button variant="ghost" onClick={closeDialog}>
                {t("paymentModes.action.cancel")}
              </Button>
              <Button
                variant="primary"
                disabled={pending}
                onClick={() => {
                  const err = nameError(dialog.name, modes);
                  if (err) return setDialog({ ...dialog, error: t(`paymentModes.error.${err}`) });
                  submit(
                    () =>
                      keyedAnswer(
                        actions.add,
                        "PaymentModesScreen.add",
                      )({
                        name: normaliseName(dialog.name),
                        isCashLike: dialog.isCashLike,
                      }),
                    (text) => setDialog({ ...dialog, error: text }),
                  );
                }}
              >
                {t("paymentModes.action.addConfirm")}
              </Button>
            </>
          }
        >
          <div className="pm-form">
            <Field
              id="pm-add-name"
              label={t("paymentModes.field.name")}
              hint={t("paymentModes.field.nameHint")}
              error={dialog.error}
              required
            >
              <Input
                id="pm-add-name"
                value={dialog.name}
                maxLength={NAME_MAX}
                autoComplete="off"
                invalid={Boolean(dialog.error)}
                onChange={(e) => setDialog({ ...dialog, name: e.target.value, error: undefined })}
              />
            </Field>
            <Toggle
              id="pm-add-cash"
              label={t("paymentModes.field.cashLike")}
              hint={t("paymentModes.field.cashLikeHint")}
              checked={dialog.isCashLike}
              onChange={(next) => setDialog({ ...dialog, isCashLike: next })}
            />
          </div>
        </Dialog>
      ) : null}

      {dialog.kind === "rename" ? (
        <Dialog
          open
          title={t("paymentModes.dialog.renameTitle")}
          onClose={closeDialog}
          footer={
            <>
              <Button variant="ghost" onClick={closeDialog}>
                {t("paymentModes.action.cancel")}
              </Button>
              <Button
                variant="primary"
                disabled={pending}
                onClick={() => {
                  const err = nameError(dialog.name, modes, dialog.mode.id);
                  if (err) return setDialog({ ...dialog, error: t(`paymentModes.error.${err}`) });
                  submit(
                    () =>
                      keyedAnswer(
                        actions.rename,
                        "PaymentModesScreen.rename",
                      )({
                        id: dialog.mode.id,
                        name: normaliseName(dialog.name),
                      }),
                    (text) => setDialog({ ...dialog, error: text }),
                  );
                }}
              >
                {t("paymentModes.action.save")}
              </Button>
            </>
          }
        >
          <Field
            id="pm-rename-name"
            label={t("paymentModes.field.name")}
            hint={t("paymentModes.field.nameHint")}
            error={dialog.error}
            required
          >
            <Input
              id="pm-rename-name"
              value={dialog.name}
              maxLength={NAME_MAX}
              autoComplete="off"
              invalid={Boolean(dialog.error)}
              onChange={(e) => setDialog({ ...dialog, name: e.target.value, error: undefined })}
            />
          </Field>
        </Dialog>
      ) : null}

      {dialog.kind === "delete" ? (
        <Dialog
          open
          title={t("paymentModes.dialog.deleteTitle")}
          description={t("paymentModes.dialog.deleteBody", { name: dialog.mode.name })}
          onClose={closeDialog}
          footer={
            <>
              <Button variant="ghost" onClick={closeDialog}>
                {t("paymentModes.action.cancel")}
              </Button>
              <Button
                variant="danger"
                disabled={pending}
                onClick={() =>
                  submit(
                    () =>
                      keyedAnswer(
                        actions.remove,
                        "PaymentModesScreen.remove",
                      )({ id: dialog.mode.id, reason: dialog.reason }),
                    (text) => setDialog({ ...dialog, error: text }),
                  )
                }
              >
                {t("paymentModes.action.deleteConfirm")}
              </Button>
            </>
          }
        >
          <Field
            id="pm-delete-reason"
            label={t("paymentModes.field.reason")}
            hint={t("paymentModes.field.reasonHint")}
            error={dialog.error}
            required
          >
            <Input
              id="pm-delete-reason"
              value={dialog.reason}
              maxLength={REASON_MAX}
              autoComplete="off"
              invalid={Boolean(dialog.error)}
              onChange={(e) => setDialog({ ...dialog, reason: e.target.value, error: undefined })}
            />
          </Field>
        </Dialog>
      ) : null}
    </div>
  );
}
