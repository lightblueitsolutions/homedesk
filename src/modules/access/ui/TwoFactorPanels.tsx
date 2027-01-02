"use client";
import { answered } from "@/core/idempotency/keyed";

import { useState } from "react";
import Link from "next/link";
import { useRouter } from "next/navigation";
import { Badge, Button, Dialog, Field, Input, SavedSignal, Select, Toggle } from "@/core/ui";
import { t } from "@/core/i18n";
import type { AdminResult } from "../admin-model";
import type { AuthenticatorSetup } from "@/core/auth/two-factor";
import { BackupCodes } from "./BackupCodes";
import { FreshStepDialog, type FreshStep, type FreshStepStart } from "./FreshStepDialog";
import "./auth.css";

/** What the database says about one person's two-factor (app.two_factor_state). */
export interface TwoFactorState {
  mode: "off" | "optional" | "mandatory";
  applies: boolean;
  role_methods: ("app" | "email")[];
  methods: ("app" | "email")[];
  user_on: boolean;
  locked: boolean;
  remember_days: number;
  self_off: boolean;
  may_turn_on: boolean;
  may_turn_off: boolean;
  has_app: boolean;
  is_super_admin: boolean;
  backup_codes: boolean;
  backup_codes_left: number;
  blocked: boolean;
  /** The end of the grace period; null when the role is not in one (standard 8.1 §5.7). */
  starts_at: string | null;
}

function errorText(res: AdminResult<unknown>): string {
  return res.ok ? "" : t(`access.admin.errors.${res.errors[0] ?? "failed"}`);
}

function Status({ s, startsAt }: { s: TwoFactorState; startsAt?: string }) {
  return (
    <p className="adm-note">
      <Badge tone={s.applies ? "brand" : "neutral"}>
        {s.applies ? t("access.twoFactor.statusOn") : t("access.twoFactor.statusOff")}
      </Badge>{" "}
      {t(`access.twoFactor.modeLine.${s.mode}`)}
      {s.starts_at && startsAt ? ` ${t("access.twoFactor.startsOn", { when: startsAt })}` : ""}
      {s.blocked ? ` ${t("access.twoFactor.blockedLine")}` : ""}
    </p>
  );
}

/** Scan, then confirm with the first code. Used on My profile. */
function AuthenticatorSetupBox({
  start,
  confirm,
  onDone,
  onFresh,
}: {
  start: () => Promise<AdminResult<AuthenticatorSetup>>;
  confirm: (sealed: string, code: string) => Promise<AdminResult<unknown>>;
  onDone: () => void;
  /** The second step there is must be given first; `again` goes on where it stopped. */
  onFresh: (again: () => void) => void;
}) {
  const [setup, setSetup] = useState<AuthenticatorSetup | null>(null);
  const [code, setCode] = useState("");
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);

  async function begin() {
    setBusy(true);
    setError(null);
    const res = await answered(start);
    setBusy(false);
    if (res.ok) setSetup(res.data);
    else if (res.errors[0] === "fresh_step_needed") onFresh(begin);
    else setError(errorText(res));
  }
  async function finish() {
    if (!setup) return;
    setBusy(true);
    setError(null);
    const res = await answered(() => confirm(setup.sealed, code));
    setBusy(false);
    if (res.ok) {
      setSetup(null);
      setCode("");
      onDone();
    } else if (res.errors[0] === "fresh_step_needed") onFresh(finish);
    else setError(errorText(res));
  }

  if (!setup) {
    return (
      <>
        {error ? <p className="auth-error">{error}</p> : null}
        <Button variant="secondary" onClick={begin} disabled={busy}>
          {t("access.twoFactor.setUpApp")}
        </Button>
      </>
    );
  }
  return (
    <div className="tf-setup">
      <p className="auth-card__line">{t("access.twoFactor.setupLine")}</p>
      <svg
        className="tf-setup__qr"
        viewBox={`-2 -2 ${setup.qr.size + 4} ${setup.qr.size + 4}`}
        role="img"
        aria-label={t("access.twoFactor.qrLabel")}
      >
        <rect x="-2" y="-2" width={setup.qr.size + 4} height={setup.qr.size + 4} fill="#fff" />
        <path d={setup.qr.d} fill="#000" />
      </svg>
      <p className="auth-line-note">{t("access.twoFactor.keyLine")}</p>
      <code className="tf-setup__key">{setup.key}</code>
      <Field label={t("access.twoFactor.codeLabel")} id="tf-setup-code">
        <Input
          id="tf-setup-code"
          value={code}
          inputMode="numeric"
          autoComplete="one-time-code"
          maxLength={6}
          onChange={(e) => setCode(e.target.value)}
        />
      </Field>
      {error ? <p className="auth-error">{error}</p> : null}
      <div className="tf-actions">
        <Button variant="ghost" onClick={() => setSetup(null)} disabled={busy}>
          {t("access.admin.cancel")}
        </Button>
        <Button variant="primary" onClick={finish} disabled={busy || code.trim().length !== 6}>
          {t("access.twoFactor.confirmApp")}
        </Button>
      </div>
    </div>
  );
}

/** My profile: my two-factor, my authenticator, and (Super Admins) backup codes. */
export function MyTwoFactor({
  state,
  startsAt,
  setOn,
  start,
  confirm,
  makeCodes,
  freshStep,
}: {
  state: TwoFactorState;
  startsAt?: string;
  setOn: (on: boolean) => Promise<AdminResult<unknown>>;
  start: () => Promise<AdminResult<AuthenticatorSetup>>;
  confirm: (sealed: string, code: string) => Promise<AdminResult<unknown>>;
  makeCodes: () => Promise<AdminResult<{ codes: string[] }>>;
  /** A Super Admin gives the second step they have before it changes (DL-5872). */
  freshStep: FreshStep;
}) {
  const router = useRouter();
  const [error, setError] = useState<string | null>(null);
  const [codes, setCodes] = useState<string[] | null>(null);
  const [askCodes, setAskCodes] = useState(false);
  const [fresh, setFresh] = useState<{ asked: FreshStepStart; again: () => void } | null>(null);
  const s = state;
  const mayToggle = s.mode === "optional" && (s.user_on ? s.may_turn_off : s.may_turn_on);

  async function toggle(next: boolean) {
    setError(null);
    const res = await answered(() => setOn(next));
    if (!res.ok && res.errors[0] === "fresh_step_needed") return askFresh(() => toggle(next));
    if (!res.ok) setError(errorText(res));
    router.refresh();
  }
  async function askFresh(again: () => void) {
    setError(null);
    const res = await answered(() => freshStep.start());
    if (res.ok) setFresh({ asked: res.data, again });
    else setError(errorText(res));
  }
  async function newCodes() {
    setAskCodes(false);
    const res = await answered(makeCodes);
    if (!res.ok && res.errors[0] === "fresh_step_needed") return askFresh(newCodes);
    if (res.ok) setCodes(res.data.codes);
    else setError(errorText(res));
    router.refresh();
  }

  return (
    <div className="app-stack">
      <Status s={s} startsAt={startsAt} />
      {s.mode === "optional" ? (
        <Toggle
          actsAtOnce
          checked={s.user_on}
          onChange={toggle}
          disabled={!mayToggle}
          label={t("access.twoFactor.myToggle")}
          hint={s.user_on && s.locked ? t("access.twoFactor.lockedHint") : undefined}
        />
      ) : null}
      {error ? <p className="auth-error">{error}</p> : null}
      {s.role_methods.includes("app") || s.is_super_admin ? (
        <div>
          <p className="adm-note">
            {s.has_app ? t("access.twoFactor.appReady") : t("access.twoFactor.appMissing")}
          </p>
          <AuthenticatorSetupBox
            start={start}
            confirm={confirm}
            onDone={() => router.refresh()}
            onFresh={askFresh}
          />
        </div>
      ) : null}
      {s.backup_codes ? (
        <div>
          <p className="adm-note">{t("access.twoFactor.backupLeft", { n: s.backup_codes_left })}</p>
          {codes ? (
            <BackupCodes codes={codes} onSaved={() => setCodes(null)} />
          ) : (
            <Button variant="secondary" onClick={() => setAskCodes(true)}>
              {t("access.twoFactor.backupMake")}
            </Button>
          )}
        </div>
      ) : null}
      <Dialog
        open={askCodes}
        onClose={() => setAskCodes(false)}
        title={t("access.twoFactor.backupMake")}
        footer={
          <>
            <Button variant="ghost" onClick={() => setAskCodes(false)}>
              {t("access.admin.cancel")}
            </Button>
            <Button variant="primary" onClick={newCodes}>
              {t("access.twoFactor.backupMake")}
            </Button>
          </>
        }
      >
        <p>{t("access.twoFactor.backupConfirm")}</p>
      </Dialog>
      <FreshStepDialog
        asked={fresh?.asked ?? null}
        step={freshStep}
        why={t("access.twoFactor.freshWhyMine")}
        onCancel={() => setFresh(null)}
        onGiven={() => {
          const again = fresh?.again;
          setFresh(null);
          again?.();
        }}
      />
    </div>
  );
}

/** Staff page: the person's switch and lock, and the reset for whoever has the right to it. */
export function StaffTwoFactor({
  staffId,
  name,
  state,
  canReset,
  save,
  reset,
}: {
  staffId: string;
  name: string;
  state: TwoFactorState;
  canReset: boolean;
  save: (staffId: string, isOn: boolean, isLocked: boolean) => Promise<AdminResult<unknown>>;
  reset: (staffId: string, identityChecked: boolean) => Promise<AdminResult<unknown>>;
}) {
  const router = useRouter();
  const [error, setError] = useState<string | null>(null);
  const [message, setMessage] = useState<string | null>(null);
  const [askReset, setAskReset] = useState(false);
  const [isKnown, setKnown] = useState(false);
  const s = state;

  async function change(isOn: boolean, isLocked: boolean) {
    setError(null);
    const res = await answered(() => save(staffId, isOn, isOn && isLocked));
    if (!res.ok) setError(errorText(res));
    router.refresh();
  }
  async function doReset() {
    setAskReset(false);
    const res = await answered(() => reset(staffId, isKnown));
    if (res.ok) setMessage(t("access.twoFactor.resetDone"));
    else setError(errorText(res));
    router.refresh();
  }

  return (
    <div className="app-stack">
      <Status s={s} />
      {s.mode === "optional" ? (
        <>
          <Toggle
            actsAtOnce
            checked={s.user_on}
            onChange={(on) => change(on, s.locked)}
            label={t("access.twoFactor.staffToggle")}
          />
          <Toggle
            actsAtOnce
            checked={s.locked}
            disabled={!s.user_on}
            onChange={(locked) => change(s.user_on, locked)}
            label={t("access.twoFactor.lockToggle")}
            hint={t("access.twoFactor.lockHint")}
          />
        </>
      ) : null}
      <p className="adm-note">
        {s.has_app ? t("access.twoFactor.theirAppReady") : t("access.twoFactor.theirAppMissing")}
      </p>
      {message ? <p className="adm-note">{message}</p> : null}
      {error ? <p className="auth-error">{error}</p> : null}
      {canReset ? (
        <div>
          <Button
            variant="danger"
            onClick={() => {
              setKnown(false);
              setAskReset(true);
            }}
          >
            {t("access.twoFactor.reset")}
          </Button>
        </div>
      ) : null}
      <Dialog
        open={askReset}
        onClose={() => setAskReset(false)}
        title={t("access.twoFactor.reset")}
        footer={
          <>
            <Button variant="ghost" onClick={() => setAskReset(false)}>
              {t("access.admin.cancel")}
            </Button>
            <Button variant="primary" onClick={doReset} disabled={!isKnown}>
              {t("access.twoFactor.reset")}
            </Button>
          </>
        }
      >
        <div className="app-stack">
          <p>{t("access.twoFactor.resetConfirm", { name })}</p>
          <Toggle
            checked={isKnown}
            onChange={setKnown}
            label={t("access.twoFactor.resetKnown", { name })}
            hint={t("access.twoFactor.resetKnownHint")}
          />
        </div>
      </Dialog>
    </div>
  );
}

export interface RoleTwoFactorValues {
  mode: "off" | "optional" | "mandatory";
  methods: ("app" | "email")[];
  remember_days: number;
  self_off: boolean;
  backup_codes: boolean;
  is_super_admin_role: boolean;
  /** The end of the grace period while it runs. */
  starts_at: string | null;
  /** The Super Admin role while another role is Mandatory: it stays Mandatory. */
  covered: boolean;
  /** What the Super Admin who reads this can give today, and what their own role allows. */
  my_ways: ("app" | "email")[];
  my_role_methods: ("app" | "email")[];
  /** The role's people without the deactivated ones, and how many of them have set it up. */
  people: number;
  people_ready: number;
}

const GRACE_DAYS = Array.from({ length: 15 }, (_, n) => n);

/** Role page: the role's two-factor (Super Admin; also on the Super Admin role). */
export function RoleTwoFactor({
  roleId,
  initial,
  startsAt,
  emailReady,
  save,
  freshStep,
}: {
  roleId: string;
  initial: RoleTwoFactorValues;
  startsAt?: string;
  emailReady: boolean;
  save: (input: {
    roleId: string;
    mode: RoleTwoFactorValues["mode"];
    methods: ("app" | "email")[];
    rememberDays: number;
    selfOff: boolean;
    backupCodes: boolean;
    graceDays?: number;
  }) => Promise<AdminResult<unknown>>;
  /** The second step that a weaker setting asks for once more. */
  freshStep: FreshStep;
}) {
  const router = useRouter();
  const [v, setV] = useState(initial);
  const [grace, setGrace] = useState(7);
  const starts = v.mode === "mandatory" && initial.mode !== "mandatory";
  // Every Mandatory role covers the Super Admins, so the one who saves must be able to give it.
  const mine = initial.is_super_admin_role ? v.methods : initial.my_role_methods;
  const setUpFirst = v.mode === "mandatory" && !mine.some((m) => initial.my_ways.includes(m));
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState<string | null>(null);
  const [fresh, setFresh] = useState<FreshStepStart | null>(null);
  const has = (m: "app" | "email") => v.methods.includes(m);
  const setMethod = (m: "app" | "email", on: boolean) =>
    setV({
      ...v,
      methods: on ? [...v.methods.filter((x) => x !== m), m] : v.methods.filter((x) => x !== m),
    });

  async function submit() {
    setBusy(true);
    setMessage(null);
    const res = await answered(() =>
      save({
        roleId,
        mode: v.mode,
        methods: v.methods,
        rememberDays: v.remember_days,
        selfOff: v.mode === "optional" && v.self_off,
        backupCodes: v.backup_codes,
        ...(starts ? { graceDays: grace } : {}),
      }),
    );
    // A weaker setting: the database wants a second step of the last 5 minutes first.
    if (!res.ok && res.errors[0] === "fresh_step_needed") {
      const step = await answered(() => freshStep.start());
      setBusy(false);
      if (step.ok) setFresh(step.data);
      else setMessage(errorText(step));
      return;
    }
    setBusy(false);
    setMessage(res.ok ? t("access.admin.saved") : errorText(res));
    if (res.ok) router.refresh();
  }

  return (
    <div className="app-stack">
      {initial.mode !== "off" ? (
        <p className="adm-note">
          {t("access.twoFactor.counter", { ready: initial.people_ready, people: initial.people })}{" "}
          {initial.people_ready < initial.people ? (
            <Link
              className="adm-link"
              href={`/staff?role=${roleId}${initial.mode === "mandatory" ? "&two=missing" : ""}`}
            >
              {t(`access.twoFactor.${initial.mode === "mandatory" ? "counterWho" : "counterAll"}`)}
            </Link>
          ) : null}
        </p>
      ) : null}
      <Field
        label={t("access.twoFactor.roleMode")}
        hint={
          initial.covered
            ? t(
                `access.twoFactor.${initial.mode === "mandatory" ? "coveredHint" : "uncoveredHint"}`,
              )
            : t(`access.twoFactor.modeHint.${v.mode}`)
        }
        id="tf-role-mode"
      >
        <Select
          id="tf-role-mode"
          value={v.mode}
          disabled={initial.covered && initial.mode === "mandatory"}
          onChange={(e) => setV({ ...v, mode: e.target.value as RoleTwoFactorValues["mode"] })}
          options={(["off", "optional", "mandatory"] as const).map((m) => ({
            value: m,
            label: t(`access.twoFactor.modes.${m}`),
          }))}
        />
      </Field>
      {v.mode === "mandatory" && initial.starts_at && startsAt ? (
        <p className="adm-note">{t("access.twoFactor.startsOn", { when: startsAt })}</p>
      ) : null}
      {starts ? (
        <Field
          label={t("access.twoFactor.grace")}
          hint={t("access.twoFactor.graceHint")}
          id="tf-grace"
        >
          <Select
            id="tf-grace"
            value={String(grace)}
            onChange={(e) => setGrace(Number(e.target.value))}
            options={GRACE_DAYS.map((n) => ({
              value: String(n),
              label:
                n === 0 ? t("access.twoFactor.graceNow") : t("access.twoFactor.graceIn", { n }),
            }))}
          />
        </Field>
      ) : null}
      {setUpFirst ? (
        <p className="adm-note">
          {initial.my_ways.length > 0 ? (
            t(`access.twoFactor.allowYours.${initial.my_ways[0]!}`)
          ) : (
            <>
              {t("access.twoFactor.setUpFirst")}{" "}
              <Link className="adm-link" href="/me#two-step">
                {t("access.twoFactor.setUpFirstLink")}
              </Link>
            </>
          )}
        </p>
      ) : null}
      {v.mode !== "off" ? (
        <>
          <Toggle
            checked={has("app")}
            onChange={(on) => setMethod("app", on)}
            label={t("access.twoFactor.methodApp")}
          />
          <Toggle
            checked={has("email")}
            onChange={(on) => setMethod("email", on)}
            label={t("access.twoFactor.methodEmail")}
            hint={emailReady ? undefined : t("access.twoFactor.emailNotReady")}
          />
          <Field
            label={t("access.twoFactor.rememberDays")}
            hint={t("access.twoFactor.rememberDaysHint")}
            id="tf-remember-days"
          >
            <Input
              id="tf-remember-days"
              type="number"
              inputMode="numeric"
              min={0}
              max={30}
              value={String(v.remember_days)}
              onChange={(e) => setV({ ...v, remember_days: Number(e.target.value) })}
            />
          </Field>
          {v.mode === "optional" ? (
            <Toggle
              checked={v.self_off}
              onChange={(on) => setV({ ...v, self_off: on })}
              label={t("access.twoFactor.selfOff")}
            />
          ) : null}
          {v.is_super_admin_role ? (
            <Toggle
              checked={v.backup_codes}
              onChange={(on) => setV({ ...v, backup_codes: on })}
              label={t("access.twoFactor.backupCodesToggle")}
            />
          ) : null}
        </>
      ) : null}
      <SavedSignal show={message === t("access.admin.saved")} />
      {message && message !== t("access.admin.saved") ? (
        <p className="adm-note">{message}</p>
      ) : null}
      <FreshStepDialog
        asked={fresh}
        step={freshStep}
        onCancel={() => setFresh(null)}
        onGiven={() => {
          setFresh(null);
          void submit();
        }}
      />
      <div>
        <Button
          variant="primary"
          onClick={submit}
          disabled={busy || setUpFirst || (v.mode !== "off" && v.methods.length === 0)}
        >
          {t("access.admin.save")}
        </Button>
      </div>
    </div>
  );
}
