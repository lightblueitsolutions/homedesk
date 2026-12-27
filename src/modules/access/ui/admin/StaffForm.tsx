"use client";
import { keyedAnswer } from "@/core/idempotency/keyed";
import type { WithKey } from "@/core/idempotency/keyed";

import Link from "next/link";
import { useEffect, useState } from "react";
import { useRouter } from "next/navigation";
import { ActionButton, Input, Select, Toggle, ToggleList } from "@/core/ui";
import { t } from "@/core/i18n";
import { PhoneInput } from "@/core/phone/PhoneInput";
import { isValidUsername } from "@/core/auth/password-policy";
import {
  isOwnerLikeRole,
  suggestUsername,
  type AdminErrorKey,
  type AdminResult,
  type ApproverChoices,
} from "../../admin-model";
import { postJson } from "../post";
import type { ExclusionsInput, StaffInput } from "../../server/admin-actions";
import type { ExcludableArea } from "@/core/permissions/catalogue";
import { Errors } from "./Errors";
import { LocationLimits, type Exclusion } from "./LocationLimits";
import { Field } from "./Field";
import "./admin.css";

export interface StaffFormInitial {
  id: string;
  fullName: string;
  username: string;
  mobile: string;
  email: string | null;
  employeeId?: string | null;
  roleId: string;
  branchIds: string[];
  joinedOn: string | null;
  /** The username freed 12 months after deactivation (DL-2862), shown as a note. */
  releasedUsername?: string | null;
  isIncentiveApprovalNeeded: boolean;
  incentiveApproverStaffId: string | null;
  /** Standard 6.4: the areas switched off for this person, per location. */
  exclusions?: Exclusion[];
}

type UsernameState = "idle" | "checking" | "available" | "taken" | "invalid";

/**
 * Add or edit a staff member (Phase 1 section 4.2). Roles offered are the ones the signed-in
 * person may give; the database checks again. Username and incentive approval: Owner only.
 * Standard steps 8 and 9: email always required and unique, optional employee ID, a live
 * "username free?" check only while adding a person or changing a username, and the Owner role
 * only through the Owner handover.
 */
export function StaffForm({
  initial,
  roles,
  branches,
  approvers,
  isOwner,
  canChangeEmail = true,
  phoneCountryCode,
  save,
  roleAreas,
  isFrontDeskHub = false,
  saveExclusions,
}: {
  initial: StaffFormInitial | null;
  roles: Array<{
    id: string;
    name: string;
    isAssignable: boolean;
    isActive: boolean;
    baseKey?: string | null;
    copiedFromRoleId?: string | null;
  }>;
  branches: Array<{ id: string; name: string }>;
  /** Who can be this person's incentive approver; only the Owner changes it (DL-6209). */
  approvers: ApproverChoices | null;
  isOwner: boolean;
  /**
   * The email signs the person in with a code, so changing it needs the right to send password
   * links. An Owner's email does not change here at all (standard 8.1 §5.6), only a missing one is
   * given by that Owner. The database checks again.
   */
  canChangeEmail?: boolean;
  phoneCountryCode: string;
  save: WithKey<(input: StaffInput) => Promise<AdminResult<{ staff_id: string }>>>;
  /** Standard 6.4: each role's areas that a location can switch off (role id -> areas). */
  roleAreas?: Record<string, ExcludableArea[]>;
  /** One front desk handles the orders of every location (DL-5923). */
  isFrontDeskHub?: boolean;
  /** Standard 6.4: saves the per-location limits after the person is saved. */
  saveExclusions?: WithKey<(input: ExclusionsInput) => Promise<AdminResult<{ staff_id: string }>>>;
}) {
  const router = useRouter();
  const isNew = initial === null;
  const [name, setName] = useState(initial?.fullName ?? "");
  const [username, setUsername] = useState(initial?.username ?? "");
  const [usernameTouched, setUsernameTouched] = useState(!isNew);
  const [mobile, setMobile] = useState(initial?.mobile ?? "");
  const [email, setEmail] = useState(initial?.email ?? "");
  const [employeeId, setEmployeeId] = useState(initial?.employeeId ?? "");
  const [checked, setChecked] = useState<{ name: string; result: UsernameState } | null>(null);
  const [roleId, setRoleId] = useState(initial?.roleId ?? "");
  const [branchIds, setBranchIds] = useState<string[]>(
    initial?.branchIds ?? (branches.length === 1 ? [branches[0]!.id] : []),
  );
  const [joinedOn, setJoinedOn] = useState(initial?.joinedOn ?? "");
  const [approval, setApproval] = useState(initial?.isIncentiveApprovalNeeded ?? true);
  const [approver, setApprover] = useState(initial?.incentiveApproverStaffId ?? "");
  const [exclusions, setExclusions] = useState<Exclusion[]>(initial?.exclusions ?? []);
  const [errors, setErrors] = useState<AdminErrorKey[]>([]);
  const [saved, setSaved] = useState(false);
  const [busy, setBusy] = useState(false);

  // The current role stays in the list even when the person may not give it (shown, not changeable).
  // An Owner-like role is never offered: it is given only by the Owner handover (DL-2884).
  const roleOptions = roles.filter(
    (r) =>
      (r.isAssignable && r.isActive && !isOwnerLikeRole(r.id, roles)) || r.id === initial?.roleId,
  );
  const ownerRoleHidden = roles.some(
    (r) => r.isAssignable && r.isActive && isOwnerLikeRole(r.id, roles) && r.id !== initial?.roleId,
  );
  const canChangeUsername = isNew || isOwner;
  // The saved role decides, not one chosen on the screen a moment ago.
  const wasOwner = initial !== null && isOwnerLikeRole(initial.roleId, roles);
  const emailHint = isNew
    ? "emailRequired"
    : canChangeEmail
      ? wasOwner
        ? "emailOwnerFirst"
        : "emailRequired"
      : wasOwner
        ? "emailOwner"
        : "emailLocked";

  // Standard 6.4: limits apply to the chosen role's areas at the chosen locations. The Owner role
  // is never limited, so the panel does not show for it.
  const areas = roleId && !isOwnerLikeRole(roleId, roles) ? (roleAreas?.[roleId] ?? []) : [];
  const limitBranches = branches.filter((b) => branchIds.includes(b.id));
  // One front desk for every location: the orders of the other locations can be closed too (DL-5923).
  const otherBranches =
    isFrontDeskHub && areas.includes("jobs")
      ? branches.filter((b) => !branchIds.includes(b.id))
      : [];
  const showLimits =
    Boolean(saveExclusions) && areas.length > 0 && limitBranches.length + otherBranches.length > 0;
  const activeExclusions = exclusions.filter(
    (e) =>
      (branchIds.includes(e.branchId) && areas.includes(e.area)) ||
      (e.area === "jobs" && otherBranches.some((b) => b.id === e.branchId)),
  );
  const hadExclusions = (initial?.exclusions?.length ?? 0) > 0;

  // The live check runs only while adding a person or changing a username (Ibrahim, step 8 note).
  const wanted = username.trim().toLowerCase();
  const checkNeeded = canChangeUsername && wanted !== "" && wanted !== (initial?.username ?? "");
  const wantedValid = checkNeeded && isValidUsername(wanted);
  useEffect(() => {
    if (!wantedValid) return;
    let stale = false;
    const timer = window.setTimeout(async () => {
      const res = await postJson("/api/access/username-check", {
        username: wanted,
        staffId: initial?.id ?? null,
      });
      if (stale) return;
      const result = res.data.result;
      setChecked({
        name: wanted,
        result:
          result === "available" || result === "taken" || result === "invalid" ? result : "idle",
      });
    }, 300);
    return () => {
      stale = true;
      window.clearTimeout(timer);
    };
  }, [wantedValid, wanted, initial?.id]);
  const usernameState: UsernameState = !checkNeeded
    ? "idle"
    : !wantedValid
      ? "invalid"
      : checked?.name === wanted
        ? checked.result
        : "checking";

  const usernameNote =
    usernameState === "checking"
      ? t("access.admin.staff.usernameChecking")
      : usernameState === "available"
        ? t("access.admin.staff.usernameAvailable")
        : usernameState === "taken"
          ? t("access.admin.staff.usernameTaken")
          : usernameState === "invalid"
            ? t("access.admin.staff.usernameFormat")
            : null;

  const submit = async () => {
    setBusy(true);
    setErrors([]);
    setSaved(false);
    const r = await keyedAnswer(
      save,
      "StaffForm.save",
    )({
      staffId: initial?.id ?? null,
      fullName: name,
      username: username.trim().toLowerCase(),
      mobile,
      email,
      employeeId,
      roleId,
      branchIds,
      joinedOn,
      isIncentiveApprovalNeeded: approval,
      incentiveApproverStaffId: approval && approver ? approver : null,
    });
    if (!r.ok) {
      setBusy(false);
      setErrors(r.errors);
      return;
    }
    // Then the per-location limits (standard 6.4), only when there is something to store or clear.
    if (saveExclusions && (activeExclusions.length > 0 || hadExclusions)) {
      const x = await keyedAnswer(
        saveExclusions,
        "StaffForm.saveExclusions",
      )({
        staffId: r.data.staff_id,
        exclusions: activeExclusions,
      });
      if (!x.ok) {
        setBusy(false);
        if (isNew) router.push(`/staff/${r.data.staff_id}?added=1&limits=failed`);
        else setErrors(x.errors);
        return;
      }
    }
    setBusy(false);
    if (isNew) router.push(`/staff/${r.data.staff_id}?added=1`);
    else {
      setSaved(true);
      router.refresh();
    }
  };

  return (
    <form
      className="app-stack"
      onSubmit={(e) => {
        e.preventDefault();
        void submit();
      }}
    >
      <section className="adm-panel">
        <h2 className="adm-panel__title">{t("access.admin.staff.profileTitle")}</h2>
        <div className="adm-grid">
          <Field label={t("access.admin.staff.fullName")} required>
            <Input
              value={name}
              maxLength={120}
              autoComplete="off"
              onChange={(e) => {
                setName(e.target.value);
                if (!usernameTouched) setUsername(suggestUsername(e.target.value));
              }}
            />
          </Field>
          <Field
            label={t("access.admin.staff.username")}
            hint={
              usernameNote ??
              (initial?.releasedUsername && !initial.username
                ? t("access.admin.staff.releasedNote", { username: initial.releasedUsername })
                : canChangeUsername
                  ? t("access.admin.staff.usernameHint")
                  : t("access.admin.staff.usernameOwnerOnly"))
            }
            required
          >
            <Input
              value={username}
              maxLength={30}
              mono
              autoComplete="off"
              autoCapitalize="none"
              spellCheck={false}
              disabled={!canChangeUsername}
              onChange={(e) => {
                setUsernameTouched(true);
                setUsername(e.target.value.toLowerCase());
              }}
            />
          </Field>
          <Field
            label={t("access.admin.staff.mobile")}
            hint={t("access.admin.staff.mobileHint", { code: phoneCountryCode })}
            required
          >
            <PhoneInput value={mobile} defaultCode={phoneCountryCode} onChange={setMobile} />
          </Field>
          <Field
            label={t("access.admin.staff.email")}
            hint={t(`access.admin.staff.${emailHint}`)}
            required
          >
            <Input
              type="email"
              inputMode="email"
              value={email}
              maxLength={254}
              autoComplete="off"
              disabled={!isNew && !canChangeEmail}
              onChange={(e) => setEmail(e.target.value)}
            />
          </Field>
          <Field
            label={t("access.admin.staff.role")}
            hint={ownerRoleHidden ? t("access.admin.staff.ownerRoleNote") : undefined}
            required
          >
            <Select
              value={roleId}
              onChange={(e) => setRoleId(e.target.value)}
              options={[
                { value: "", label: t("access.admin.staff.chooseRole") },
                ...roleOptions.map((r) => ({ value: r.id, label: r.name })),
              ]}
            />
          </Field>
          <Field
            label={t("access.admin.staff.employeeId")}
            hint={t("access.admin.staff.employeeIdHint")}
          >
            <Input
              value={employeeId}
              maxLength={30}
              autoComplete="off"
              onChange={(e) => setEmployeeId(e.target.value)}
            />
          </Field>
          <Field label={t("access.admin.staff.joinedOn")}>
            <Input type="date" value={joinedOn} onChange={(e) => setJoinedOn(e.target.value)} />
          </Field>
        </div>
      </section>

      <section className="adm-panel">
        <h2 className="adm-panel__title">{t("access.admin.staff.branchesTitle")}</h2>
        <p className="adm-muted">{t("access.admin.staff.branchesHint")}</p>
        <ToggleList
          showBulk={branches.length > 3}
          items={branches.map((b) => ({
            id: b.id,
            label: b.name,
            checked: branchIds.includes(b.id),
          }))}
          onChange={(id, next) =>
            setBranchIds((cur) => (next ? [...cur, id] : cur.filter((x) => x !== id)))
          }
          onSetAll={(next) => setBranchIds(next ? branches.map((b) => b.id) : [])}
        />
      </section>

      {showLimits ? (
        <LocationLimits
          branches={limitBranches}
          ordersOnly={otherBranches}
          areas={areas}
          value={activeExclusions}
          onChange={setExclusions}
        />
      ) : null}

      {isOwner ? (
        <section className="adm-panel">
          <h2 className="adm-panel__title">{t("access.admin.staff.incentiveTitle")}</h2>
          <Toggle
            checked={approval}
            onChange={setApproval}
            label={t("access.admin.staff.approvalNeeded")}
            hint={t("access.admin.staff.approvalNeededHint")}
          />
          {approval ? (
            <Field
              label={t("access.admin.staff.approver")}
              hint={t("access.admin.staff.approverHint")}
            >
              <Select
                value={approver}
                onChange={(e) => setApprover(e.target.value)}
                options={[
                  { value: "", label: t("access.admin.staff.approverDefault") },
                  ...(approvers?.people ?? []).map((a) => ({
                    value: a.id,
                    label: a.can_approve
                      ? a.name
                      : t("access.admin.staff.approverCannot", { name: a.name }),
                  })),
                ]}
              />
            </Field>
          ) : null}
        </section>
      ) : initial && approvers ? (
        <section className="adm-panel">
          <h2 className="adm-panel__title">{t("access.admin.staff.incentiveTitle")}</h2>
          <p>
            {initial.isIncentiveApprovalNeeded
              ? t("access.admin.staff.approverIs", {
                  name:
                    approvers.people.find((a) => a.id === approvers.current)?.name ??
                    t("access.admin.staff.approverDefault"),
                })
              : t("access.admin.staff.approvalOff")}
          </p>
          <p className="adm-muted">{t("access.admin.staff.approverOwnerOnly")}</p>
        </section>
      ) : null}

      <Errors errors={errors} />
      <div className="adm-buttons">
        <ActionButton
          busy={busy}
          done={saved}
          variant="primary"
          type="submit"
          disabled={usernameState === "taken" || usernameState === "checking"}
        >
          {isNew ? t("access.admin.staff.addSubmit") : t("access.admin.save")}
        </ActionButton>
        {isNew ? (
          <Link className="adm-link-button adm-link-button--secondary" href="/staff">
            {t("access.admin.cancel")}
          </Link>
        ) : null}
      </div>
    </form>
  );
}
