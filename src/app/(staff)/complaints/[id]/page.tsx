import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { BranchFormats } from "@/core/regional/BranchFormats";
import { userClient } from "@/core/auth/supabase";
import { ComplaintDetailScreen } from "@/modules/complaints/ui/ComplaintDetailScreen";
import { loadComplaint, loadOptions, loadPhotos } from "@/modules/complaints/server/data";
import {
  abandonComplaintPhoto,
  addComplaintNote,
  assignComplaint,
  complaintPhotoLink,
  prepareComplaintPhoto,
  removeComplaintPhoto,
  setComplaintStatus,
} from "@/modules/complaints/server/actions";
import { isUuid } from "@/modules/complaints/model";

export const metadata: Metadata = {
  title: `${t("complaints.detail.title")} · ${t("shell.product.name")}`,
};

/** One complaint. Row level security decides whether this person may see it at all. */
export default async function ComplaintPage({ params }: { params: Promise<{ id: string }> }) {
  const me = await requireStaff();
  const { id } = await params;
  if (!isUuid(id)) notFound();
  const db = await userClient();
  const detail = await loadComplaint(db, id);
  if (!detail) notFound();
  const [options, photos] = await Promise.all([
    detail.can_manage ? loadOptions(db, detail.complaint.branch_id) : Promise.resolve(null),
    loadPhotos(db, id),
  ]);
  return (
    <BranchFormats tenantId={me.tenantId} branchId={detail.complaint.branch_id}>
      <ComplaintDetailScreen
        detail={detail}
        staff={options?.staff ?? []}
        actions={{
          setStatus: setComplaintStatus,
          addNote: addComplaintNote,
          assign: assignComplaint,
        }}
        photos={photos}
        photoActions={{
          prepare: prepareComplaintPhoto,
          abandon: abandonComplaintPhoto,
          remove: removeComplaintPhoto,
          link: complaintPhotoLink,
        }}
      />
    </BranchFormats>
  );
}
