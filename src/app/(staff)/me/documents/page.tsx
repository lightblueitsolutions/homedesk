import type { Metadata } from "next";
import { PageHeader } from "@/core/ui";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { loadDocumentTypes, loadStaffDocumentsOf } from "@/modules/staff-documents/server/data";
import {
  abandonStaffDocument,
  listDocumentViews,
  openStaffDocument,
  prepareStaffDocument,
  removeStaffDocument,
  updateStaffDocument,
} from "@/modules/staff-documents/server/actions";
import { AddDocumentForm, DocumentList } from "@/modules/staff-documents/ui/StaffDocuments";
import "@/modules/staff-documents/ui/staff-documents.css";

export const dynamic = "force-dynamic";

export const metadata: Metadata = {
  title: `${t("staffDocuments.mine.title")} · ${t("shell.product.name")}`,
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
 * My documents (phone-first): every staff member adds their own ID proof, licence or vehicle papers.
 * They see what they sent and when it expires; only the Owner and "View staff documents" open files.
 */
export default async function MyDocumentsPage() {
  const me = await requireStaff();
  const [types, mine] = await Promise.all([loadDocumentTypes(), loadStaffDocumentsOf(me.staffId)]);
  return (
    <div className="app-stack">
      <PageHeader
        title={t("staffDocuments.mine.title")}
        breadcrumbs={[t("access.profile.breadcrumb")]}
      />
      <section className="sdoc-panel">
        <h2 className="sdoc-panel__title">{t("staffDocuments.add.title")}</h2>
        <p className="sdoc-muted">{t("staffDocuments.mine.hint")}</p>
        <AddDocumentForm types={types} actions={actions} />
      </section>
      <section className="sdoc-panel">
        <h2 className="sdoc-panel__title">{t("staffDocuments.mine.listTitle")}</h2>
        <DocumentList
          docs={mine?.documents ?? []}
          types={types}
          showStaff={false}
          isDesk={mine?.is_desk ?? false}
          isOwner={mine?.is_owner ?? false}
          actions={actions}
          emptyKey="staffDocuments.mine.empty"
        />
      </section>
    </div>
  );
}
