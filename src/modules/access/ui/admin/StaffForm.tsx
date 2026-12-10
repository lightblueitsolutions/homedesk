"use client";
import { keyed } from "@/core/idempotency/keyed";
import type { WithKey } from "@/core/idempotency/keyed";

import Link from "next/link";
import { useState } from "react";
import { useRouter } from "next/navigation";
import { Button, Input, Select, Toggle, ToggleList } from "@/core/ui";
import { t } from "@/core/i18n";
import { suggestUsername, type AdminErrorKey, type AdminResult } from "../../admin-model";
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
  roleId: string;
  branchIds: string[];
  joinedOn: string | null;
  isIncentiveApprovalNeeded: boolean;
  incentiveApproverStaffId: string | null;
}

/**
 * Add or edit a staff member (Phase 1 section 4.2). Roles offered are the ones the signed-in
 * person may give; the database checks again. Username and incentive approval: Owner only.
 */
export function StaffForm({
  initial,
  roles,
  branches,
  approvers,
  isOwner,
  emailRequired,
  phoneCountryCode,
  save,
}: {
  initial: StaffFormInitial | null;
  roles: Array<{ id: string; name: string; isAssignable: boolean; isActive: boolean }>;
  branches: Array<{ id: string; name: string }>;
  approvers: Array<{ id: string; name: string }>;
  isOwner: boolean;
  emailRequired: boolean;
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
  const roleOptions = roles.filter(
    (r) => (r.isAssignable && r.isActive) || r.id === initial?.roleId,
  );
  const canChangeUsername = isNew || isOwner;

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
              canChangeUsername
                ? t("access.admin.staff.usernameHint")
                : t("access.admin.staff.usernameOwnerOnly")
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
            <Input
              type="tel"
              inputMode="numeric"
              value={mobile}
              maxLength={15}
              autoComplete="off"
              onChange={(e) => setMobile(e.target.value.replace(/[^0-9]/g, ""))}
            />
          </Field>
          <Field
            label={t("access.admin.staff.email")}
            hint={
              emailRequired
                ? t("access.admin.staff.emailRequired")
                : t("access.admin.staff.emailHint")
            }
            required={emailRequired}
          >
            <Input
              type="email"
              inputMode="email"
              value={email}
              maxLength={254}
              autoComplete="off"
              onChange={(e) => setEmail(e.target.value)}
            />
          </Field>
          <Field label={t("access.admin.staff.role")} required>
            <Select
              value={roleId}
              onChange={(e) => setRoleId(e.target.value)}
              options={[
                { value: "", label: t("access.admin.staff.chooseRole") },
                ...roleOptions.map((r) => ({ value: r.id, label: r.name })),
              ]}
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
        <Button variant="primary" type="submit" disabled={busy}>
          {isNew ? t("access.admin.staff.addSubmit") : t("access.admin.save")}
        </Button>
        {isNew ? (
          <Link className="adm-link-button adm-link-button--secondary" href="/staff">
            {t("access.admin.cancel")}
          </Link>
        ) : null}
      </div>
    </form>
  );
}
