import Link from "next/link";
import type { Metadata } from "next";
import { PageHeader, StatTile } from "@/core/ui";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { isUuid } from "@/core/auth/route";
import {
  loadDocumentTypes,
  loadOverview,
  loadStaffChoices,
  loadStaffDocumentsOf,
} from "@/modules/staff-documents/server/data";
import {
  abandonStaffDocument,
  listDocumentViews,
  openStaffDocument,
  prepareStaffDocument,
  removeStaffDocument,
  updateStaffDocument,
} from "@/modules/staff-documents/server/actions";
import {
  AddDocumentForm,
  DocumentList,
  StaffPicker,
} from "@/modules/staff-documents/ui/StaffDocuments";
import "@/modules/staff-documents/ui/staff-documents.css";

export const dynamic = "force-dynamic";

export const metadata: Metadata = {
  title: `${t("staffDocuments.overview.title")} · ${t("shell.product.name")}`,
};

const actions = {
  prepare: prepareStaffDocument,
  abandon: abandonStaffDocument,
  update: updateStaffDocument,
  remove: removeStaffDocument,
  open: openStaffDocument,
  views: listDocumentViews,
};

/**
 * Staff documents (section 13): for the Owner and roles with "View staff documents". Everyone's
 * documents, soonest expiry first, or one person's with the form to add one. Opening a file is
 * logged before the link exists.
 */
export default async function StaffDocumentsPage({
  searchParams,
}: {
  searchParams: Promise<{ staff?: string; show?: string }>;
}) {
  await requireStaff("access.view_staff_documents");
  const { staff, show } = await searchParams;
  const staffId = isUuid(staff) ? staff : undefined;
  const filter = show === "expiring" ? "expiring" : "all";
  const [types, people, overview, person] = await Promise.all([
    loadDocumentTypes(),
    loadStaffChoices(),
    staffId ? Promise.resolve(null) : loadOverview(filter),
    staffId ? loadStaffDocumentsOf(staffId) : Promise.resolve(null),
  ]);
  const crumbs = [t("staffDocuments.nav.list")];

  if (staffId) {
    if (!person || !person.is_desk) {
      return (
        <div className="app-stack">
          <PageHeader title={t("staffDocuments.overview.title")} breadcrumbs={crumbs} />
          <StaffPicker staff={people} current={staffId} />
          <p className="sdoc-muted">{t("staffDocuments.overview.notAllowed")}</p>
        </div>
      );
    }
    return (
      <div className="app-stack">
        <PageHeader title={person.staff_name} breadcrumbs={crumbs} />
        <StaffPicker staff={people} current={staffId} />
        <section className="sdoc-panel">
          <h2 className="sdoc-panel__title">{t("staffDocuments.overview.theirDocuments")}</h2>
          <DocumentList
            docs={person.documents}
            types={types}
            showStaff={false}
            isDesk
            isOwner={person.is_owner}
            actions={actions}
            emptyKey="staffDocuments.list.empty"
          />
        </section>
        <section className="sdoc-panel">
          <h2 className="sdoc-panel__title">{t("staffDocuments.add.title")}</h2>
          <AddDocumentForm types={types} staffId={staffId} actions={actions} />
        </section>
      </div>
    );
  }

  const docs = overview?.documents ?? [];
  const expired = docs.filter((d) => d.expiry_state === "expired").length;
  const expiring = docs.filter((d) => d.expiry_state === "expiring").length;
  return (
    <div className="app-stack">
      <PageHeader title={t("staffDocuments.overview.title")} breadcrumbs={crumbs} />
      <p className="sdoc-muted">{t("staffDocuments.overview.hint")}</p>
      {filter === "all" ? (
        <div className="sdoc-summary">
          <StatTile label={t("staffDocuments.overview.expired")} value={expired} />
          <StatTile label={t("staffDocuments.overview.expiring")} value={expiring} />
          <StatTile label={t("staffDocuments.overview.total")} value={docs.length} />
        </div>
      ) : null}
      <StaffPicker staff={people} />
      <nav className="sdoc-filter" aria-label={t("staffDocuments.overview.filter")}>
        <Link href="/staff-documents" aria-current={filter === "all" ? "page" : undefined}>
          {t("staffDocuments.overview.showAll")}
        </Link>
        <Link
          href="/staff-documents?show=expiring"
          aria-current={filter === "expiring" ? "page" : undefined}
        >
          {t("staffDocuments.overview.showExpiring")}
        </Link>
      </nav>
      <section className="sdoc-panel">
        <DocumentList
          docs={docs}
          types={types}
          showStaff
          isDesk
          isOwner={overview?.is_owner ?? false}
          actions={actions}
          emptyKey={
            filter === "expiring"
              ? "staffDocuments.list.noneExpiring"
              : "staffDocuments.list.emptyAll"
          }
        />
      </section>
    </div>
  );
}
