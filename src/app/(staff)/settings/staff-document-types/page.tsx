import { MayChange } from "@/core/ui/may-change";
import { maySetting } from "@/core/permissions/settings-access";
import type { Metadata } from "next";
import { requireScreen } from "@/modules/settings/server/frame";
import { PageHeader } from "@/core/ui";
import { t } from "@/core/i18n";

import { loadDocumentTypes } from "@/modules/staff-documents/server/data";
import { saveDocumentType } from "@/modules/staff-documents/server/actions";
import { DocumentTypesScreen } from "@/modules/staff-documents/ui/DocumentTypesScreen";

export const metadata: Metadata = {
  title: `${t("staffDocuments.types.title")} · ${t("shell.product.name")}`,
};

/** Settings, Company and staff: the company's list of staff document types (section 13). */
export default async function StaffDocumentTypesPage() {
  const me = await requireScreen("staff_document_types", "/settings/staff-document-types");
  const types = await loadDocumentTypes();
  return (
    <MayChange ok={maySetting(me, "staff_document_types", "manage")} still>
      <div className="app-stack">
        <PageHeader
          title={t("staffDocuments.types.title")}
          breadcrumbs={[t("settings.home.title"), t("settings.home.sections.company")]}
        />
        <DocumentTypesScreen types={types} save={saveDocumentType} />
      </div>
    </MayChange>
  );
}
