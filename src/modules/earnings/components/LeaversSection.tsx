"use client";
import { keyedAnswer } from "@/core/idempotency/keyed";
import type { WithKey } from "@/core/idempotency/keyed";

import Link from "next/link";
import { useState } from "react";
import { ActionButton, Badge, Button, Dialog, Icon, Input, Select } from "@/core/ui";
import { t } from "@/core/i18n";
import { useFormats } from "@/core/regional/RegionalProvider";
import { Field } from "@/modules/customers/components/Field";
import type { EarningsResult, Leaver } from "../model";
import { EarningsErrors, useAction } from "./shared";

export type ContinuePlanAction = WithKey<
  (input: {
    planId: string;
    payTo: string;
    endsOn: string;
    reason: string;
  }) => Promise<EarningsResult<{ continued_id: string }>>
>;

/** Running recurring orders whose signer left (DL-6212): the Owner may continue each one once. */
export function LeaversSection({
  leavers,
  today,
  action,
}: {
  leavers: Leaver[];
  today: string;
  action: ContinuePlanAction;
}) {
  const formats = useFormats();
  const [open, setOpen] = useState<Leaver | null>(null);
  return (
    <section className="earn-section" aria-labelledby="earn-leavers">
      <h2 className="earn-section__title" id="earn-leavers">
        {t("earnings.leavers.title")}
      </h2>
      <p className="earn-muted">{t("earnings.leavers.hint")}</p>
      <ul className="earn-list">
        {leavers.map((l) => {
          const c = l.continued;
          const paying = c && !c.has_left && c.ends_on >= today;
          return (
            <li key={l.plan_id} className="earn-item">
              <div className="earn-item__body">
                <span className="earn-strong">
                  {l.customer_name || t("earnings.leavers.noName")}
                </span>
                <span className="earn-muted">
                  {[
                    t("earnings.leavers.signedBy", {
                      name: l.signer_name,
                      date: formats.day(l.left_on),
                    }),
                    l.workspace_name,
                    l.branch_name,
                    t("earnings.leavers.runsTo", { date: formats.day(l.plan_ends_on) }),
                  ].join(" · ")}
                </span>
                {c ? (
                  <span className="earn-muted">
                    {t("earnings.leavers.continuedFor", {
                      name: c.name,
                      date: formats.day(c.ends_on),
                      reason: c.reason,
                    })}
                    {c.has_left
                      ? ` ${t("earnings.leavers.continuedLeft", { name: c.name })}`
                      : null}
                  </span>
                ) : null}
                <div className="earn-item__meta">
                  {paying ? (
                    <Badge tone="brand" glyph={<Icon name="check" size={12} />}>
                      {t("earnings.leavers.continued")}
                    </Badge>
                  ) : (
                    <Badge tone="warn" glyph={<Icon name="clock" size={12} />}>
                      {t("earnings.leavers.stopped")}
                    </Badge>
                  )}
                  <Link className="earn-open-link" href={`/recurring/${l.plan_id}`}>
                    {t("earnings.leavers.open")}
                  </Link>
                </div>
              </div>
              {c ? null : (
                <Button variant="secondary" onClick={() => setOpen(l)}>
                  {t("earnings.leavers.continue")}
                </Button>
              )}
            </li>
          );
        })}
      </ul>
      {open ? (
        <ContinueDialog leaver={open} today={today} action={action} onClose={() => setOpen(null)} />
      ) : null}
    </section>
  );
}

function ContinueDialog({
  leaver,
  today,
  action,
  onClose,
}: {
  leaver: Leaver;
  today: string;
  action: ContinuePlanAction;
  onClose: () => void;
}) {
  const [payTo, setPayTo] = useState("");
  const [endsOn, setEndsOn] = useState(leaver.plan_ends_on);
  const [reason, setReason] = useState("");
  const { busy, errors, run } = useAction();
  return (
    <Dialog
      open
      title={t("earnings.leavers.dialogTitle")}
      description={t("earnings.leavers.dialogHint")}
      onClose={onClose}
      footer={
        <div className="earn-actions">
          <Button variant="ghost" onClick={onClose}>
            {t("earnings.common.cancel")}
          </Button>
          <ActionButton
            busyLabel={t("core.feel.working")}
            variant="primary"
            disabled={busy || !payTo || !endsOn || !reason.trim()}
            doneLabel={false}
            onAction={async () => {
              const done = await run(() =>
                keyedAnswer(
                  action,
                  "ContinueDialog.action",
                )({ planId: leaver.plan_id, payTo, endsOn, reason }),
              );
              if (done) onClose();
            }}
          >
            {t("earnings.leavers.continue")}
          </ActionButton>
        </div>
      }
    >
      <>
        <p className="earn-muted">
          {[leaver.customer_name || t("earnings.leavers.noName"), leaver.workspace_name].join(
            " · ",
          )}
        </p>
        <Field label={t("earnings.leavers.payTo")} required>
          <Select
            value={payTo}
            onChange={(e) => setPayTo(e.target.value)}
            options={[
              { value: "", label: t("earnings.leavers.choose") },
              {
                value: leaver.signer_id,
                label: t("earnings.leavers.hasLeft", { name: leaver.signer_name }),
              },
              ...leaver.people.map((p) => ({ value: p.id, label: p.name })),
            ]}
          />
        </Field>
        <Field label={t("earnings.leavers.until")} required>
          <Input
            type="date"
            min={today}
            max={leaver.plan_ends_on}
            value={endsOn}
            onChange={(e) => setEndsOn(e.target.value)}
          />
        </Field>
        <Field label={t("earnings.common.reason")} required>
          <Input value={reason} maxLength={300} onChange={(e) => setReason(e.target.value)} />
        </Field>
        <EarningsErrors errors={errors} />
      </>
    </Dialog>
  );
}
