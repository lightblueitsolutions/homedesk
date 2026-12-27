"use client";

import Link from "next/link";
import { useMemo, useState } from "react";
import { Badge, Input, PageHeader, Select } from "@/core/ui";
import { t } from "@/core/i18n";
import {
  filterStaff,
  sortStaff,
  statusKey,
  statusTone,
  twoFactorTone,
  TWO_FACTOR_STATUSES,
  type StaffFilter,
  type StaffRow,
} from "../../admin-model";
import { Field } from "./Field";
import "./admin.css";

/** Staff list: search and filters by branch, role and status (Phase 1 section 4.1). */
export function StaffList({
  rows,
  branches,
  roles,
  canAdd,
  isOwner,
  initialStatus = "",
  initialRoleId = "",
  initialTwoFactor = "",
}: {
  rows: StaffRow[];
  branches: Array<{ id: string; name: string }>;
  roles: Array<{ id: string; name: string }>;
  canAdd: boolean;
  isOwner: boolean;
  initialStatus?: StaffFilter["status"];
  /** From the set-up counter of a role page. */
  initialRoleId?: string;
  initialTwoFactor?: StaffFilter["twoFactor"];
}) {
  const [f, setF] = useState<StaffFilter>({
    q: "",
    branchId: "",
    roleId: roles.some((r) => r.id === initialRoleId) ? initialRoleId : "",
    status: initialStatus,
    twoFactor: initialTwoFactor,
  });
  const shown = useMemo(() => sortStaff(filterStaff(rows, f)), [rows, f]);
  const branchName = new Map(branches.map((b) => [b.id, b.name]));
  const locked = rows.filter((r) => r.status === "locked").length;

  return (
    <div className="app-stack">
      <PageHeader
        title={t("access.admin.staff.title")}
        breadcrumbs={[t("access.admin.nav.group")]}
        actions={
          <div className="adm-buttons">
            {isOwner ? (
              <Link className="adm-link-button adm-link-button--secondary" href="/staff/roles">
                {t("access.admin.staff.roles")}
              </Link>
            ) : null}
            {canAdd ? (
              <Link className="adm-link-button" href="/staff/new">
                {t("access.admin.staff.add")}
              </Link>
            ) : null}
          </div>
        }
      />
      {locked > 0 ? (
        <p className="adm-note" role="status">
          {t("access.admin.staff.lockedWaiting", { count: locked })}
        </p>
      ) : null}
      <div className="adm-filters" role="search">
        <Field label={t("access.admin.staff.search")}>
          <Input
            type="search"
            value={f.q}
            maxLength={60}
            placeholder={t("access.admin.staff.searchHint")}
            onChange={(e) => setF({ ...f, q: e.target.value })}
          />
        </Field>
        <Field label={t("access.admin.staff.branch")}>
          <Select
            value={f.branchId}
            onChange={(e) => setF({ ...f, branchId: e.target.value })}
            options={[
              { value: "", label: t("access.admin.staff.allBranches") },
              ...branches.map((b) => ({ value: b.id, label: b.name })),
            ]}
          />
        </Field>
        <Field label={t("access.admin.staff.role")}>
          <Select
            value={f.roleId}
            onChange={(e) => setF({ ...f, roleId: e.target.value })}
            options={[
              { value: "", label: t("access.admin.staff.allRoles") },
              ...roles.map((r) => ({ value: r.id, label: r.name })),
            ]}
          />
        </Field>
        <Field label={t("access.admin.staff.status")}>
          <Select
            value={f.status}
            onChange={(e) => setF({ ...f, status: e.target.value as StaffFilter["status"] })}
            options={[
              { value: "", label: t("access.admin.staff.allStatuses") },
              { value: "active", label: t("access.status.active") },
              { value: "locked", label: t("access.status.locked") },
              { value: "suspended", label: t("access.status.suspended") },
              { value: "disabled", label: t("access.status.disabled") },
              { value: "no_sign_in", label: t("access.status.noSignIn") },
            ]}
          />
        </Field>
        <Field label={t("access.twoFactor.title")}>
          <Select
            value={f.twoFactor}
            onChange={(e) => setF({ ...f, twoFactor: e.target.value as StaffFilter["twoFactor"] })}
            options={[
              { value: "", label: t("access.twoFactor.state.any") },
              ...TWO_FACTOR_STATUSES.map((s) => ({
                value: s,
                label: t(`access.twoFactor.state.${s}`),
              })),
              { value: "missing", label: t("access.twoFactor.state.missing") },
            ]}
          />
        </Field>
      </div>
      <p className="adm-muted" aria-live="polite">
        {t("access.admin.staff.count", { shown: shown.length, total: rows.length })}
      </p>
      {shown.length === 0 ? (
        <p className="app-empty">{t("access.admin.staff.empty")}</p>
      ) : (
        <ul className="adm-list" aria-label={t("access.admin.staff.title")}>
          {shown.map((r) => (
            <li key={r.id} className="adm-row adm-row--staff">
              <div>
                <Link className="adm-row__title" href={`/staff/${r.id}`}>
                  {r.fullName}
                </Link>
                <div className="adm-row__sub">{r.username}</div>
              </div>
              <div>
                <span className="adm-label">{t("access.admin.staff.role")}</span>
                {r.roleName}
              </div>
              <div>
                <span className="adm-label">{t("access.admin.staff.branches")}</span>
                {r.branchIds
                  .map((b) => branchName.get(b))
                  .filter(Boolean)
                  .join(", ") || "-"}
              </div>
              <div>
                <Badge tone={statusTone[statusKey(r)]}>{t(`access.status.${statusKey(r)}`)}</Badge>
              </div>
              <div>
                <span className="adm-label">{t("access.twoFactor.title")}</span>
                {r.twoFactor ? (
                  <Badge tone={twoFactorTone[r.twoFactor]}>
                    {t(`access.twoFactor.state.${r.twoFactor}`)}
                  </Badge>
                ) : (
                  "-"
                )}
              </div>
            </li>
          ))}
        </ul>
      )}
    </div>
  );
}
