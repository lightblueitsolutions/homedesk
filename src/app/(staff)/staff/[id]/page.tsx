import Link from "next/link";
import { requireSetting } from "@/modules/settings/server/frame";
import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { Badge, CopyButton, PageHeader } from "@/core/ui";
import { t } from "@/core/i18n";
import { can } from "@/core/auth/access";
import { isUuid } from "@/core/auth/route";
import {
  loadBranches,
  loadRoleAreas,
  loadRoles,
  loadStaffDetail,
  loadStaffExclusions,
  loadApproverChoices,
  loadTenantBasics,
} from "@/modules/access/server/admin-data";
import { saveModuleExclusions, saveStaff } from "@/modules/access/server/admin-actions";
import { StaffForm } from "@/modules/access/ui/admin/StaffForm";
import { StaffTabs } from "@/modules/access/ui/admin/ActivityList";
import { isOwnerLikeRole, statusKey, statusTone } from "@/modules/access/admin-model";
import { StaffAccessActions, type Action } from "@/modules/access/ui/StaffAccessActions";
import { userClient } from "@/core/auth/supabase";
import { removeStaffPhoto, setStaffPhoto } from "@/modules/field-extras/server/actions";
import { StaffPhotoPanel } from "@/modules/field-extras/ui/StaffPhotoPanel";
import { SessionList } from "@/modules/access/ui/SessionList";
import { loadSessions } from "@/modules/access/server/sessions-data";
import { endSession } from "@/modules/access/server/session-actions";
import { isEmailConfigured } from "@/core/auth/email";
import { StaffTwoFactor, type TwoFactorState } from "@/modules/access/ui/TwoFactorPanels";
import {
  resetStaffTwoFactor,
  saveStaffTwoFactor,
} from "@/modules/access/server/two-factor-actions";
import "@/modules/access/ui/admin/admin.css";
import { getFormats } from "@/core/regional/server";

export const metadata: Metadata = {
  title: `${t("access.admin.staff.detailTitle")} · ${t("shell.product.name")}`,
};

/** Staff detail: profile, branches, role, status, devices and the account actions (section 4.1). */
export default async function StaffDetailPage({
  params,
  searchParams,
}: {
  params: Promise<{ id: string }>;
  searchParams: Promise<{ added?: string; limits?: string }>;
}) {
  const me = await requireSetting("access.manage_staff", "/staff");
  const { id } = await params;
  const { added, limits } = await searchParams;
  if (!isUuid(id)) notFound();
  const [staff, roles, branches, approvers, basics, formats, roleAreas, exclusions] =
    await Promise.all([
      loadStaffDetail(id),
      loadRoles(),
      loadBranches(),
      loadApproverChoices(id),
      loadTenantBasics(me.tenantId),
      getFormats(me.tenantId),
      loadRoleAreas(),
      loadStaffExclusions(id),
    ]);
  if (!staff) notFound();

  const isSelf = staff.id === me.staffId;
  const role = roles.find((r) => r.id === staff.roleId);
  // Showing a button is not permission: the server and the database check each action again.
  const manageable = me.isOwner || (!isSelf && Boolean(role?.isAssignable));
  const allowed: Action[] = isSelf
    ? []
    : ([
        (me.isOwner || can(me, "access.unblock_accounts")) && manageable ? "unblock" : null,
        (me.isOwner || can(me, "access.manage_staff")) && manageable ? "disable" : null,
        me.isOwner ? "reenable" : null,
        me.isOwner ? "sign-out-everywhere" : null,
        (me.isOwner || can(me, "access.issue_reset_links")) && manageable ? "link" : null,
        (me.isOwner || can(me, "access.manage_staff")) && manageable ? "suspend" : null,
        (me.isOwner || can(me, "access.manage_staff")) && manageable ? "unsuspend" : null,
        (me.isOwner || can(me, "access.issue_reset_links")) && manageable ? "force-password" : null,
        (me.isOwner || can(me, "access.issue_reset_links")) && manageable
          ? "cancel-force-password"
          : null,
      ].filter(Boolean) as Action[]);
  const branchName = new Map(branches.map((b) => [b.id, b.name]));
  const when = (iso: string | null) => formats.dateTime(iso) || "-";
  const sk = statusKey(staff);
  const photo =
    manageable && !isSelf
      ? await (
          await userClient()
        )
          .from("staff_photos")
          .select("id")
          .eq("staff_id", staff.id)
          .maybeSingle()
      : null;

  // Each person's devices: the Super Admin only (standard 5.5); the database checks it again.
  // null from the read means it failed: the section then says so.
  const showSessions = me.isOwner && staff.hasSignIn;
  const sessions = showSessions ? await loadSessions(me.tenantId, { staffId: staff.id }) : null;

  // Two-factor (standard 6.1 §5.7): the Super Admin, or whoever manages this person; the database
  // answers nothing to anyone else.
  const twoFactor =
    manageable && !isSelf
      ? ((
          await (
            await userClient()
          ).rpc("access_two_factor", { p_staff_id: staff.id, p_email_ready: isEmailConfigured() })
        ).data as TwoFactorState | null)
      : null;

  return (
    <div className="app-stack">
      <PageHeader
        title={staff.fullName}
        breadcrumbs={[t("access.admin.nav.group"), t("access.admin.staff.title")]}
        meta={<Badge tone={statusTone[sk]}>{t(`access.status.${sk}`)}</Badge>}
      />
      <StaffTabs
        staffId={staff.id}
        current="profile"
        showActivity={me.isOwner || can(me, "access.view_activity_log")}
      />
      {added ? (
        <p className="adm-note" role="status">
          {t("access.admin.staff.addedNote")}
        </p>
      ) : null}
      {limits === "failed" ? (
        <p className="adm-note adm-note--warn" role="alert">
          {t("access.admin.staff.locationLimits.notSaved")}
        </p>
      ) : null}
      <section className="adm-panel">
        <dl className="adm-facts">
          <div>
            <dt>{t("access.admin.staff.username")}</dt>
            <dd>{staff.username}</dd>
          </div>
          <div>
            <dt>{t("access.admin.staff.role")}</dt>
            <dd>{staff.roleName}</dd>
          </div>
          <div>
            <dt>{t("access.admin.staff.branches")}</dt>
            <dd>{staff.branchIds.map((b) => branchName.get(b) ?? "-").join(", ") || "-"}</dd>
          </div>
          <div>
            <dt>{t("access.admin.staff.devices")}</dt>
            <dd>{t("platform.tenant.devices", { count: staff.liveSessions })}</dd>
          </div>
          <div>
            <dt>{t("access.admin.staff.lastSignIn")}</dt>
            <dd>{when(staff.lastSignedInAt)}</dd>
          </div>
          {staff.linkExpiresAt ? (
            <div>
              <dt>{t("access.admin.staff.linkOpen")}</dt>
              <dd>{t("access.admin.staff.linkUntil", { time: when(staff.linkExpiresAt) })}</dd>
            </div>
          ) : null}
          {staff.userNumber ? (
            <div>
              <dt>{t("access.userId")}</dt>
              <dd className="adm-copy">
                <span className="adm-copy__value">{staff.userNumber}</span>
                <CopyButton value={staff.userNumber} what={t("access.userId")} />
              </dd>
            </div>
          ) : null}
          {staff.employeeId ? (
            <div>
              <dt>{t("access.admin.staff.employeeId")}</dt>
              <dd>{staff.employeeId}</dd>
            </div>
          ) : null}
          {staff.status === "suspended" && staff.suspendedReason ? (
            <div>
              <dt>{t("access.admin.staff.suspendedReason")}</dt>
              <dd>{staff.suspendedReason}</dd>
            </div>
          ) : null}
          {staff.status === "disabled" && staff.disabledReason ? (
            <div>
              <dt>{t("access.admin.staff.disabledReason")}</dt>
              <dd>{staff.disabledReason}</dd>
            </div>
          ) : null}
        </dl>
        {staff.status === "locked" ? (
          <p className="adm-note">{t("access.admin.staff.lockedNote")}</p>
        ) : null}
        {staff.forcePasswordReset && staff.status !== "disabled" ? (
          <p className="adm-note">{t("access.admin.staff.passwordAskedNote")}</p>
        ) : null}
        {!staff.hasSignIn && staff.status !== "disabled" ? (
          <p className="adm-muted">{t("access.admin.staff.noSignInNote")}</p>
        ) : null}
        {allowed.length ? (
          <StaffAccessActions
            staff={{
              id: staff.id,
              fullName: staff.fullName,
              status: staff.status,
              hasSignIn: staff.hasSignIn,
              passwordAsked: staff.forcePasswordReset,
              mobile: staff.mobile,
            }}
            allowed={allowed}
            phoneCountryCode={basics.phoneCountryCode}
          />
        ) : null}
        {me.isOwner &&
        !isSelf &&
        staff.status === "active" &&
        staff.hasSignIn &&
        staff.email &&
        !isOwnerLikeRole(staff.roleId, roles) ? (
          <Link className="adm-link" href={`/owner-handover?to=${staff.id}`}>
            {t("access.handover.makeOwner")}
          </Link>
        ) : null}
        {me.isOwner || can(me, "access.view_staff_documents") ? (
          <Link className="adm-link" href={`/staff-documents?staff=${staff.id}`}>
            {t("staffDocuments.staffLink")}
          </Link>
        ) : null}
      </section>
      {showSessions ? (
        <section className="adm-panel">
          <h2 className="adm-panel__title">{t("access.sessions.staffTitle")}</h2>
          <p className="adm-muted">{t("access.sessions.staffHint")}</p>
          <SessionList rows={sessions} endOne={endSession} />
        </section>
      ) : null}
      {twoFactor ? (
        <section className="adm-panel">
          <h2 className="adm-panel__title">{t("access.twoFactor.title")}</h2>
          <StaffTwoFactor
            staffId={staff.id}
            name={staff.fullName}
            state={twoFactor}
            canReset={(me.isOwner || can(me, "access.reset_two_factor")) && staff.hasSignIn}
            save={saveStaffTwoFactor}
            reset={resetStaffTwoFactor}
          />
        </section>
      ) : null}
      {photo ? (
        <StaffPhotoPanel
          staffId={staff.id}
          name={staff.fullName}
          hasPhoto={Boolean(photo.data)}
          forSelf={false}
          save={setStaffPhoto}
          remove={removeStaffPhoto}
        />
      ) : null}
      {manageable && (!isSelf || me.isOwner) ? (
        <StaffForm
          initial={{ ...staff, exclusions }}
          roles={roles}
          roleAreas={roleAreas}
          isFrontDeskHub={basics.isFrontDeskHub}
          saveExclusions={saveModuleExclusions}
          branches={branches
            .filter((b) => b.isActive || staff.branchIds.includes(b.id))
            .map((b) => ({ id: b.id, name: b.name }))}
          approvers={approvers}
          isOwner={me.isOwner}
          canChangeEmail={
            isOwnerLikeRole(staff.roleId, roles)
              ? isSelf && !staff.email
              : me.isOwner || can(me, "access.issue_reset_links")
          }
          phoneCountryCode={basics.phoneCountryCode}
          save={saveStaff}
        />
      ) : (
        <p className="adm-muted">
          {isSelf ? t("access.admin.staff.selfNote") : t("access.admin.staff.ownerOnlyNote")}
        </p>
      )}
    </div>
  );
}
