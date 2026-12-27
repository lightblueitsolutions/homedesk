"use client";

import { useRouter } from "next/navigation";
import { useEffect, useRef, useState, type FormEvent, type ReactNode } from "react";
import { Button, Field, Input, SavedSignal, Select, Toggle, isSavedNote } from "@/core/ui";
import { t } from "@/core/i18n";
import { HeldFields, useHeld } from "@/core/ui/held-fields";
import { refreshWhenReached } from "@/core/ui/refresh-when-reached";
import { useRefreshAndWait } from "@/core/ui/refresh-and-wait";
import { errorKey, postJson } from "@/modules/access/ui/post";
import type { ModuleState, TenantStatus } from "../model";
import "./platform-console.css";
import { isBuiltModule } from "@/core/modules/built";
import { isUnclear, NO_ANSWER } from "@/core/idempotency/keyed";

// The Super admin's controls on one tenant (Phase 4 sections 3.2, 6 to 9). Each form posts to the
// subscription door; the database checks the Super admin again, applies every rule and logs the
// change. Support never gets this component (the page shows the read-only cards instead).

export interface TenantControlsProps {
  tenantId: string;
  tenantName: string;
  planKey: string | null;
  billingCycle: "monthly" | "yearly";
  allowedBranches: number;
  paidUntil: string | null;
  status: TenantStatus;
  hasAppointmentsAddon: boolean;
  removalScheduledAt: string | null;
  plans: { planKey: string; name: string; isActive: boolean }[];
  modules: ModuleState[];
  payments: { id: string; label: string; reversible: boolean }[];
}

const newKey = () =>
  typeof crypto !== "undefined" && "randomUUID" in crypto
    ? crypto.randomUUID()
    : "00000000-0000-4000-8000-000000000000".replace(/0/g, () =>
        Math.floor(Math.random() * 16).toString(16),
      );

function useDoor(tenantId: string) {
  const router = useRouter();
  const [, refreshAndWait] = useRefreshAndWait();
  const [busy, setBusy] = useState(false);
  const [msg, setMsg] = useState<{ kind: "ok" | "error"; text: string } | null>(null);
  const [held, heard, free] = useHeld();
  const [isStarting, setStarting] = useState(false);
  const live = useRef({ held, busy });
  useEffect(() => {
    live.current = { held, busy };
  }, [held, busy]);
  async function send(action: string, values: Record<string, unknown>, okText?: string) {
    setBusy(true);
    setMsg(null);
    const res = await postJson(`/api/platform/subscription/${action}`, {
      tenant_id: tenantId,
      values,
    });
    // A gateway's own page, or a fault the server could not name, does not say what happened.
    heard(
      isUnclear({ status: res.status, error: res.data.error }) && res.data.error !== "invalid"
        ? NO_ANSWER
        : { ok: res.ok },
    );
    setBusy(false);
    if (!res.ok) {
      const key = errorKey(res.data);
      setMsg({
        kind: "error",
        text: t(`platform.controls.errors.${key}`, { from: String(res.data.from ?? "") }),
      });
      return false;
    }
    const effect = typeof res.data.effect === "string" ? res.data.effect : null;
    setMsg({
      kind: "ok",
      text:
        okText ??
        (effect
          ? t(`platform.controls.effect.${effect}`, { from: String(res.data.from ?? "") })
          : t("platform.controls.saved")),
    });
    router.refresh();
    return true;
  }
  /** These forms stay on the page: a held one starts anew once the page was read again. */
  const startOver = (clear: () => void) => {
    setStarting(true);
    const start = async () => {
      await refreshAndWait();
      setStarting(false);
      // Saved after all, or pressed again meanwhile: that press says how it ended.
      if (!live.current.held || live.current.busy) return;
      setMsg(null);
      clear();
      free();
    };
    refreshWhenReached(() => void start());
  };
  return { busy, msg, send, held, startOver, isStarting };
}

/** The way out of a held form: look at what was recorded, then type again. */
function StartOver({ door, clear }: { door: ReturnType<typeof useDoor>; clear: () => void }) {
  if (!door.held) return null;
  return (
    <Button
      variant="ghost"
      disabled={door.busy || door.isStarting}
      aria-busy={door.isStarting}
      onClick={() => door.startOver(clear)}
    >
      {t("platform.controls.startOver")}
    </Button>
  );
}

function Box({ id, title, children }: { id: string; title: string; children: ReactNode }) {
  return (
    <section className="pc-card" aria-labelledby={id}>
      <h3 id={id} className="platform-h2">
        {title}
      </h3>
      {children}
    </section>
  );
}

function Msg({ msg }: { msg: { kind: "ok" | "error"; text: string } | null }) {
  // "Saved." is the green tick; refusals and what a change does stay in words.
  const saved = isSavedNote(msg ? { ok: msg.kind === "ok", text: msg.text } : null);
  if (!msg || saved) return <SavedSignal show={saved} message={msg?.text} />;
  return (
    <p
      className={msg.kind === "ok" ? "pc-ok" : "pc-error"}
      role={msg.kind === "ok" ? "status" : "alert"}
    >
      {msg.text}
    </p>
  );
}

function PlanForm(p: TenantControlsProps) {
  const door = useDoor(p.tenantId);
  const [plan, setPlan] = useState(p.planKey ?? "");
  const [cycle, setCycle] = useState(p.billingCycle);
  return (
    <Box id="ctl-plan" title={t("platform.controls.planTitle")}>
      <form
        className="platform-form"
        onSubmit={(e: FormEvent) => {
          e.preventDefault();
          void door.send("change_plan", { plan_key: plan, billing_cycle: cycle });
        }}
      >
        <Field label={t("platform.tenants.plan")} id="ctl-plan-key">
          <Select
            id="ctl-plan-key"
            value={plan}
            onChange={(e) => setPlan(e.target.value)}
            options={p.plans
              .filter((x) => x.isActive || x.planKey === p.planKey)
              .map((x) => ({ value: x.planKey, label: x.name }))}
          />
        </Field>
        <Field label={t("platform.tenant.cycle")} id="ctl-cycle">
          <Select
            id="ctl-cycle"
            value={cycle}
            onChange={(e) => setCycle(e.target.value as "monthly" | "yearly")}
            options={(["monthly", "yearly"] as const).map((c) => ({
              value: c,
              label: t(`platform.cycle.${c}`),
            }))}
          />
        </Field>
        <p className="pc-muted platform-form__wide">{t("platform.controls.planHint")}</p>
        <Msg msg={door.msg} />
        <div className="platform-form__actions platform-form__wide">
          <Button type="submit" variant="primary" disabled={door.busy}>
            {t("platform.controls.planSave")}
          </Button>
        </div>
      </form>
    </Box>
  );
}

function ModuleRow({ tenantId, m }: { tenantId: string; m: ModuleState }) {
  const door = useDoor(tenantId);
  return (
    <li className="pc-list__item">
      <span>
        <strong>{t(`platform.modules.${m.moduleKey}`)}</strong>
        <div className="pc-muted">
          {t("platform.tenant.fromPlan", {
            state: m.fromPlan ? t("core.toggle.on") : t("core.toggle.off"),
          })}
          {m.isRequired ? ` · ${t("platform.tenant.required")}` : ""}
        </div>
        <Msg msg={door.msg} />
      </span>
      {m.isRequired ? (
        <span className="pc-ok">{t("core.toggle.on")}</span>
      ) : (
        <Select
          aria-label={t("platform.controls.overrideFor", {
            module: t(`platform.modules.${m.moduleKey}`),
          })}
          value={m.overrideState}
          disabled={door.busy}
          onChange={(e) =>
            void door.send("set_override", { module_key: m.moduleKey, state: e.target.value })
          }
          options={(["from_plan", "on", "off"] as const).map((s) => ({
            value: s,
            label: t(`platform.controls.overrideState.${s}`),
          }))}
        />
      )}
    </li>
  );
}

function ModulesForm(p: TenantControlsProps) {
  const door = useDoor(p.tenantId);
  return (
    <Box id="ctl-mod" title={t("platform.controls.modulesTitle")}>
      <p className="pc-muted">{t("platform.controls.modulesHint")}</p>
      <ul className="pc-list">
        {p.modules
          .filter((m) => isBuiltModule(m.moduleKey))
          .map((m) => (
            <ModuleRow key={m.moduleKey} tenantId={p.tenantId} m={m} />
          ))}
      </ul>
      <Toggle
        label={t("platform.tenant.appointments")}
        hint={t("platform.controls.appointmentsHint")}
        checked={p.hasAppointmentsAddon}
        disabled={door.busy}
        onChange={(on) => void door.send("set_appointments", { on })}
      />
      <Msg msg={door.msg} />
    </Box>
  );
}

function BranchesForm(p: TenantControlsProps) {
  const door = useDoor(p.tenantId);
  const [count, setCount] = useState(String(p.allowedBranches));
  return (
    <Box id="ctl-br" title={t("platform.tenant.allowedBranches")}>
      <form
        className="platform-form"
        onSubmit={(e: FormEvent) => {
          e.preventDefault();
          void door.send("set_branches", { allowed_branches: Number(count) });
        }}
      >
        <Field
          label={t("platform.tenant.allowedBranches")}
          hint={t("platform.controls.branchesHint")}
          id="ctl-br-n"
        >
          <Input
            id="ctl-br-n"
            inputMode="numeric"
            value={count}
            maxLength={4}
            onChange={(e) => setCount(e.target.value.replace(/\D/g, ""))}
          />
        </Field>
        <Msg msg={door.msg} />
        <div className="platform-form__actions platform-form__wide">
          <Button type="submit" variant="primary" disabled={door.busy}>
            {t("platform.controls.save")}
          </Button>
        </div>
      </form>
    </Box>
  );
}

const NEXT_STATES: Record<TenantStatus, TenantStatus[]> = {
  active: ["read_only", "suspended"],
  read_only: ["active", "suspended"],
  suspended: ["active", "read_only", "scheduled_for_removal"],
  scheduled_for_removal: ["active", "suspended"],
  removed: [],
};

function StateForm(p: TenantControlsProps) {
  const door = useDoor(p.tenantId);
  const choices = NEXT_STATES[p.status];
  const [to, setTo] = useState<TenantStatus | "">(choices[0] ?? "");
  const [reason, setReason] = useState("");
  const [paidUntil, setPaidUntil] = useState(p.paidUntil ?? "");
  const [paidReason, setPaidReason] = useState("");
  // Back to Active needs a paid until of today or later, or the hourly run undoes it (review S2-1).
  const [activeUntil, setActiveUntil] = useState("");
  if (p.status === "removed") return null;
  return (
    <Box id="ctl-state" title={t("platform.controls.stateTitle")}>
      <form
        className="platform-form"
        onSubmit={(e: FormEvent) => {
          e.preventDefault();
          const values: Record<string, unknown> = { status: to, reason };
          if (to === "active" && activeUntil) values.paid_until = activeUntil;
          void door.send("set_state", values).then((ok) => ok && setReason(""));
        }}
      >
        <Field label={t("platform.controls.moveTo")} id="ctl-state-to">
          <Select
            id="ctl-state-to"
            value={to}
            onChange={(e) => setTo(e.target.value as TenantStatus)}
            options={choices.map((s) => ({ value: s, label: t(`platform.status.${s}`) }))}
          />
        </Field>
        <Field
          label={t("platform.controls.reason")}
          hint={t("platform.controls.reasonHint")}
          id="ctl-state-r"
        >
          <Input
            id="ctl-state-r"
            value={reason}
            maxLength={300}
            onChange={(e) => setReason(e.target.value)}
          />
        </Field>
        {to === "active" ? (
          <Field
            label={t("platform.controls.activeUntil")}
            hint={t("platform.controls.activeUntilHint")}
            id="ctl-state-paid"
          >
            <Input
              id="ctl-state-paid"
              type="date"
              value={activeUntil}
              onChange={(e) => setActiveUntil(e.target.value)}
            />
          </Field>
        ) : null}
        <p className="pc-muted platform-form__wide">{t("platform.controls.stateHint")}</p>
        <div className="platform-form__actions platform-form__wide">
          <Button type="submit" variant="primary" disabled={door.busy || !to}>
            {t("platform.controls.stateSave")}
          </Button>
        </div>
      </form>
      <form
        className="platform-form"
        onSubmit={(e: FormEvent) => {
          e.preventDefault();
          void door
            .send("set_paid_until", { paid_until: paidUntil || null, reason: paidReason })
            .then((ok) => ok && setPaidReason(""));
        }}
      >
        <Field label={t("platform.tenants.paidUntil")} id="ctl-paid">
          <Input
            id="ctl-paid"
            type="date"
            value={paidUntil}
            onChange={(e) => setPaidUntil(e.target.value)}
          />
        </Field>
        <Field label={t("platform.controls.reason")} id="ctl-paid-r">
          <Input
            id="ctl-paid-r"
            value={paidReason}
            maxLength={300}
            onChange={(e) => setPaidReason(e.target.value)}
          />
        </Field>
        <div className="platform-form__actions platform-form__wide">
          <Button type="submit" variant="secondary" disabled={door.busy}>
            {t("platform.controls.paidSave")}
          </Button>
        </div>
      </form>
      <Msg msg={door.msg} />
    </Box>
  );
}

function PaymentForm(p: TenantControlsProps) {
  const door = useDoor(p.tenantId);
  // Taking a payment back is its own save, with its own answer.
  const back = useDoor(p.tenantId);
  const empty = {
    amount: "",
    paid_on: "",
    method: "",
    reference: "",
    period_from: "",
    period_to: "",
    note: "",
  };
  const [v, setV] = useState(empty);
  const [key, setKey] = useState(newKey);
  const [rev, setRev] = useState({
    id: p.payments.find((x) => x.reversible)?.id ?? "",
    reason: "",
  });
  const [revKey, setRevKey] = useState(newKey);
  const clear = () => {
    setV(empty);
    setKey(newKey());
  };
  const clearBack = () => {
    setRev({ id: "", reason: "" });
    setRevKey(newKey());
  };
  const field = (k: keyof typeof empty, type = "text") => (
    <Field label={t(`platform.controls.pay.${k}`)} id={`ctl-pay-${k}`}>
      <Input
        id={`ctl-pay-${k}`}
        type={type}
        inputMode={k === "amount" ? "decimal" : undefined}
        value={v[k]}
        maxLength={k === "note" ? 300 : 120}
        onChange={(e) => setV({ ...v, [k]: e.target.value })}
      />
    </Field>
  );
  const reversible = p.payments.filter((x) => x.reversible);
  // The one the list shows. A held form keeps its own, also when the page was read again under it.
  const revId =
    back.held || reversible.some((x) => x.id === rev.id) ? rev.id : (reversible[0]?.id ?? "");
  return (
    <Box id="ctl-pay" title={t("platform.controls.payTitle")}>
      <form
        className="platform-form"
        onSubmit={(e: FormEvent) => {
          e.preventDefault();
          void door
            .send("record_payment", { ...v, amount: Number(v.amount), request_key: key })
            .then((ok) => ok && clear());
        }}
      >
        <HeldFields held={door.held}>
          {field("amount")}
          {field("paid_on", "date")}
          {field("method")}
          {field("reference")}
          {field("period_from", "date")}
          {field("period_to", "date")}
          {field("note")}
        </HeldFields>
        <p className="pc-muted platform-form__wide">{t("platform.controls.payHint")}</p>
        <div className="platform-form__actions platform-form__wide">
          <Button type="submit" variant="primary" disabled={door.busy}>
            {t("platform.controls.paySave")}
          </Button>
          <StartOver door={door} clear={clear} />
        </div>
      </form>
      {reversible.length > 0 ? (
        <form
          className="platform-form"
          onSubmit={(e: FormEvent) => {
            e.preventDefault();
            setRev({ ...rev, id: revId });
            void back
              .send("reverse_payment", {
                payment_id: revId,
                reason: rev.reason,
                request_key: revKey,
              })
              .then((ok) => ok && clearBack());
          }}
        >
          <HeldFields held={back.held}>
            <Field label={t("platform.controls.reverseWhich")} id="ctl-rev">
              <Select
                id="ctl-rev"
                value={revId}
                onChange={(e) => setRev({ ...rev, id: e.target.value })}
                options={reversible.map((x) => ({ value: x.id, label: x.label }))}
              />
            </Field>
            <Field label={t("platform.controls.reason")} id="ctl-rev-r">
              <Input
                id="ctl-rev-r"
                value={rev.reason}
                maxLength={300}
                onChange={(e) => setRev({ ...rev, reason: e.target.value })}
              />
            </Field>
          </HeldFields>
          <div className="platform-form__actions platform-form__wide">
            <Button type="submit" variant="secondary" disabled={back.busy || !revId}>
              {t("platform.controls.reverseSave")}
            </Button>
            <StartOver door={back} clear={clearBack} />
          </div>
        </form>
      ) : null}
      <Msg msg={door.msg} />
      <Msg msg={back.msg} />
    </Box>
  );
}

function SmsPriceForm(p: TenantControlsProps) {
  const door = useDoor(p.tenantId);
  const [price, setPrice] = useState("");
  const [key, setKey] = useState(newKey);
  const clear = () => {
    setPrice("");
    setKey(newKey());
  };
  return (
    <Box id="ctl-sms" title={t("platform.tenant.smsPriceTitle")}>
      <form
        className="platform-form"
        onSubmit={(e: FormEvent) => {
          e.preventDefault();
          void door
            .send("set_sms_price", { price: Number(price), request_key: key })
            .then((ok) => ok && clear());
        }}
      >
        <HeldFields held={door.held}>
          <Field
            label={t("platform.controls.smsPrice")}
            hint={t("platform.controls.smsPriceHint")}
            id="ctl-sms-p"
          >
            <Input
              id="ctl-sms-p"
              inputMode="decimal"
              value={price}
              maxLength={10}
              onChange={(e) => setPrice(e.target.value)}
            />
          </Field>
          <Msg msg={door.msg} />
        </HeldFields>
        <div className="platform-form__actions platform-form__wide">
          <Button type="submit" variant="primary" disabled={door.busy || price === ""}>
            {t("platform.controls.save")}
          </Button>
          <StartOver door={door} clear={clear} />
        </div>
      </form>
    </Box>
  );
}

function RemoveForm(p: TenantControlsProps) {
  const door = useDoor(p.tenantId);
  const [name, setName] = useState("");
  const [reason, setReason] = useState("");
  if (p.status !== "scheduled_for_removal") return null;
  const from = p.removalScheduledAt
    ? new Date(new Date(p.removalScheduledAt).getTime() + 7 * 86_400_000)
    : null;
  return (
    <Box id="ctl-rm" title={t("platform.controls.removeTitle")}>
      <p className="pc-error">{t("platform.controls.removeWarning")}</p>
      {from ? (
        <p className="pc-muted">
          {t("platform.controls.removeFrom", { date: from.toISOString().slice(0, 10) })}
        </p>
      ) : null}
      <form
        className="platform-form"
        onSubmit={(e: FormEvent) => {
          e.preventDefault();
          void door.send("remove", { confirm_name: name, reason }, t("platform.controls.removed"));
        }}
      >
        <Field label={t("platform.controls.typeName", { name: p.tenantName })} id="ctl-rm-n">
          <Input
            id="ctl-rm-n"
            value={name}
            maxLength={200}
            autoComplete="off"
            onChange={(e) => setName(e.target.value)}
          />
        </Field>
        <Field label={t("platform.controls.reason")} id="ctl-rm-r">
          <Input
            id="ctl-rm-r"
            value={reason}
            maxLength={300}
            onChange={(e) => setReason(e.target.value)}
          />
        </Field>
        <Msg msg={door.msg} />
        <div className="platform-form__actions platform-form__wide">
          <Button
            type="submit"
            variant="danger"
            disabled={door.busy || name.trim().toLowerCase() !== p.tenantName.trim().toLowerCase()}
          >
            {t("platform.controls.removeSave")}
          </Button>
        </div>
      </form>
    </Box>
  );
}

/** Every Super admin control for one tenant. */
export function TenantControls(p: TenantControlsProps) {
  if (p.status === "removed") {
    return <p className="pc-note">{t("platform.controls.removedNote")}</p>;
  }
  return (
    <div className="pc-grid">
      <PlanForm key={`plan-${p.planKey ?? ""}-${p.billingCycle}`} {...p} />
      <ModulesForm {...p} />
      <BranchesForm {...p} />
      <StateForm key={`state-${p.status}`} {...p} />
      <PaymentForm {...p} />
      <SmsPriceForm {...p} />
      <RemoveForm {...p} />
    </div>
  );
}
