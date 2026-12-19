"use client";
import { keyed } from "@/core/idempotency/keyed";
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
} from "../../admin-model";
import { postJson } from "../post";
import type { StaffInput } from "../../server/admin-actions";
import { Errors } from "./Errors";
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
  approvers: Array<{ id: string; name: string }>;
  isOwner: boolean;
  /**
   * The email signs the person in with a code, so changing it needs the right to send password
   * links, and an Owner's email only that Owner (review B1). The database checks again.
   */
  canChangeEmail?: boolean;
  phoneCountryCode: string;
  save: WithKey<(input: StaffInput) => Promise<AdminResult<{ staff_id: string }>>>;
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
    const r = await keyed(save)({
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
    setBusy(false);
    if (!r.ok) {
      setErrors(r.errors);
      return;
    }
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
            hint={
              isNew || canChangeEmail
                ? t("access.admin.staff.emailRequired")
                : t("access.admin.staff.emailLocked")
            }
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
                  ...approvers
                    .filter((a) => a.id !== initial?.id)
                    .map((a) => ({ value: a.id, label: a.name })),
                ]}
              />
            </Field>
          ) : null}
        </section>
      ) : null}

      <Errors errors={errors} />
      {saved ? (
        <p className="adm-note" role="status">
          {t("access.admin.saved")}
        </p>
      ) : null}
      <div className="adm-buttons">
        <ActionButton
          busy={busy}
          doneLabel={false}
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
