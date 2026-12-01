import "server-only";
import { userClient } from "@/core/auth/supabase";
import type { DocumentType, DocumentView, StaffDocument, StaffDocumentsOf } from "../model";

// Reads run as the signed-in person; each database read decides what that person may see.

export async function loadDocumentTypes(): Promise<DocumentType[]> {
  const { data } = await (await userClient()).rpc("staff_document_types");
  return (data as DocumentType[] | null) ?? [];
}

export async function loadStaffDocumentsOf(staffId: string): Promise<StaffDocumentsOf | null> {
  const { data } = await (await userClient()).rpc("staff_documents_for", { p_staff_id: staffId });
  return (data as StaffDocumentsOf | null) ?? null;
}

export async function loadOverview(
  filter: "all" | "expiring",
): Promise<{ is_owner: boolean; documents: StaffDocument[] } | null> {
  const { data } = await (await userClient()).rpc("staff_documents_overview", { p_filter: filter });
  return (data as { is_owner: boolean; documents: StaffDocument[] } | null) ?? null;
}

export async function loadViews(documentId: string): Promise<DocumentView[] | null> {
  const { data } = await (
    await userClient()
  ).rpc("staff_document_views", { p_document_id: documentId });
  return (data as DocumentView[] | null) ?? null;
}

/** Staff the person may add documents for (the database checks again on every add). */
export async function loadStaffChoices(): Promise<{ id: string; name: string }[]> {
  const { data } = await (
    await userClient()
  )
    .from("staff_profiles")
    .select("id, full_name, status")
    .neq("status", "disabled")
    .order("full_name");
  return ((data as { id: string; full_name: string }[] | null) ?? []).map((s) => ({
    id: s.id,
    name: s.full_name,
  }));
}
