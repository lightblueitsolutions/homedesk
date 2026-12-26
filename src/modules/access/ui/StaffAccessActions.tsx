"use client";

import { useState } from "react";
import { ActionButton, Button, Dialog, Field, Input } from "@/core/ui";
import { t } from "@/core/i18n";
import { whatsAppDigits } from "@/core/phone";
import { takeKey } from "@/core/idempotency/keyed";
import { errorKey, postJson } from "./post";
import "./auth.css";

export interface StaffRowFacts {
  id: string;
  fullName: string;
  status: "active" | "locked" | "suspended" | "disabled";
  hasSignIn: boolean;
  /** A new password has been asked for and not yet chosen (standard step 9). */
  passwordAsked?: boolean;
  mobile?: string;
}

export type Action =
  | "unblock"
  | "disable"
  | "reenable"
  | "sign-out-everywhere"
  | "link"
  | "suspend"
  | "unsuspend"
  | "force-password"
  | "cancel-force-password"
  // Standard 6.1 §5.7: the Product Admin resets two-step sign-in on a verified request.
  | "two-factor-reset";

/** Actions that carry a written reason. */
const WITH_REASON: Action[] = ["disable", "reenable", "suspend", "unsuspend", "two-factor-reset"];
/** Actions that run on the first tap, with no confirmation. */
const DIRECT: Action[] = ["unblock", "link", "cancel-force-password"];

/**
 * The account actions for one staff member, as the signed-in person is allowed to use them.
 * The server and the database check every action again; showing a button is not permission.
 */
export function StaffAccessActions({
  staff,
  allowed,
  phoneCountryCode,
}: {
  staff: StaffRowFacts;
  allowed: Action[];
  phoneCountryCode: string;
}) {
  const [open, setOpen] = useState<Action | null>(null);
  const [reason, setReason] = useState("");
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const [link, setLink] = useState<{ url: string; mobile?: string } | null>(null);
  const [copied, setCopied] = useState(false);

  const show = (a: Action) =>
    allowed.includes(a) &&
    ((a === "unblock" && staff.status === "locked") ||
      (a === "disable" && staff.status !== "disabled") ||
      (a === "reenable" && staff.status === "disabled") ||
      (a === "sign-out-everywhere" && staff.hasSignIn && staff.status !== "disabled") ||
      (a === "link" && staff.status !== "disabled") ||
      (a === "suspend" && (staff.status === "active" || staff.status === "locked")) ||
      (a === "unsuspend" && staff.status === "suspended") ||
      (a === "force-password" &&
        staff.hasSignIn &&
        !staff.passwordAsked &&
        staff.status !== "disabled") ||
      (a === "cancel-force-password" && !!staff.passwordAsked && staff.status !== "disabled") ||
      (a === "two-factor-reset" && staff.hasSignIn && staff.status !== "disabled"));

  async function run(a: Action) {
    setBusy(true);
    setError(null);
    // One key per tap, kept when the network dropped so a retry cannot act twice (DL-2402).
    const values = WITH_REASON.includes(a) ? { reason } : {};
    const one = takeKey(`access:${staff.id}:${a}`, values);
    const res = await postJson(
      a === "two-factor-reset"
        ? `/api/platform/two-factor-reset/${staff.id}`
        : `/api/access/staff/${staff.id}/${a}`,
      { ...values, requestKey: one.key },
    );
    one.answered({ status: res.status, error: res.data.error });
    setBusy(false);
    if (!res.ok) {
      setError(t(`access.actions.errors.${errorKey(res.data)}`));
      return;
    }
    if (a === "link" && typeof res.data.url === "string") {
      setLink({
        url: res.data.url,
        mobile: typeof res.data.mobile === "string" ? res.data.mobile : undefined,
      });
      setOpen(null);
      return;
    }
    setOpen(null);
    window.location.reload();
  }

  const confirmText: Partial<Record<Action, string>> = {
    disable: t("access.actions.confirmDisable", { name: staff.fullName }),
    reenable: t("access.actions.confirmReenable", { name: staff.fullName }),
    "sign-out-everywhere": t("access.actions.confirmSignOut", { name: staff.fullName }),
    suspend: t("access.actions.confirmSuspend", { name: staff.fullName }),
    unsuspend: t("access.actions.confirmUnsuspend", { name: staff.fullName }),
    "force-password": t("access.actions.confirmForcePassword", { name: staff.fullName }),
    "two-factor-reset": t("access.actions.confirmTwoFactorReset", { name: staff.fullName }),
  };
  const labels: Record<Action, string> = {
    unblock: t("access.actions.unblock"),
    disable: t("access.actions.disable"),
    reenable: t("access.actions.reenable"),
    "sign-out-everywhere": t("access.actions.signOutEverywhere"),
    link: staff.hasSignIn ? t("access.actions.issueLink") : t("access.actions.issueSetupLink"),
    suspend: t("access.actions.suspend"),
    unsuspend: t("access.actions.unsuspend"),
    "force-password": t("access.actions.forcePassword"),
    "cancel-force-password": t("access.actions.cancelForcePassword"),
    "two-factor-reset": t("access.actions.twoFactorReset"),
  };
  const order: Action[] = [
    "unblock",
    "unsuspend",
    "link",
    "force-password",
    "cancel-force-password",
    "sign-out-everywhere",
    "two-factor-reset",
    "suspend",
    "disable",
    "reenable",
  ];
  const waHref = link?.mobile
    ? `https://wa.me/${whatsAppDigits(link.mobile, phoneCountryCode) ?? ""}?text=${encodeURIComponent(
        t("access.actions.whatsAppText", { name: staff.fullName, url: link.url }),
      )}`
    : undefined;

  return (
    <div className="access-actions">
      {order.filter(show).map((a) => (
        <ActionButton
          actsAtOnce={DIRECT.includes(a)}
          busyLabel={t("core.feel.working")}
          key={a}
          size="sm"
          variant={a === "disable" || a === "suspend" ? "danger" : "secondary"}
          onAction={() => {
            setReason("");
            setError(null);
            if (DIRECT.includes(a)) return run(a);
            setOpen(a);
          }}
          doneLabel={false}
        >
          {labels[a]}
        </ActionButton>
      ))}
      {error && !open ? (
        <span className="access-actions__error" role="alert">
          {error}
        </span>
      ) : null}

      <Dialog
        open={open !== null}
        title={open ? labels[open] : ""}
        description={open ? confirmText[open] : undefined}
        onClose={() => setOpen(null)}
        footer={
          <>
            <Button variant="secondary" onClick={() => setOpen(null)}>
              {t("access.actions.cancel")}
            </Button>
            <ActionButton
              busyLabel={t("core.feel.working")}
              variant={open === "disable" || open === "suspend" ? "danger" : "primary"}
              disabled={busy || (!!open && WITH_REASON.includes(open) && reason.trim().length < 3)}
              onAction={() => open && run(open)}
              doneLabel={false}
            >
              {t("access.actions.confirm")}
            </ActionButton>
          </>
        }
      >
        {open && WITH_REASON.includes(open) ? (
          <Field
            label={t("access.actions.reason")}
            hint={t("access.actions.reasonHint")}
            id={`reason-${staff.id}`}
          >
            <Input
              id={`reason-${staff.id}`}
              value={reason}
              onChange={(e) => setReason(e.target.value)}
              maxLength={500}
            />
          </Field>
        ) : null}
        {error ? <p role="alert">{error}</p> : null}
      </Dialog>

      <Dialog
        open={link !== null}
        title={labels.link}
        description={t("access.actions.linkReady")}
        onClose={() => setLink(null)}
        footer={
          <>
            {waHref ? (
              <a
                className="access-actions__wa"
                href={waHref}
                target="_blank"
                rel="noopener noreferrer"
              >
                {t("access.actions.sendWhatsApp")}
              </a>
            ) : null}
            <Button
              variant="primary"
              onClick={() => {
                if (link) void navigator.clipboard?.writeText(link.url).then(() => setCopied(true));
              }}
            >
              {copied ? t("access.actions.copied") : t("access.actions.copy")}
            </Button>
          </>
        }
      >
        <Input readOnly value={link?.url ?? ""} mono aria-label={t("access.actions.copy")} />
      </Dialog>
    </div>
  );
}
