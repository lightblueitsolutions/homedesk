import { notFound } from "next/navigation";
import { requireSetting } from "@/modules/settings/server/frame";

import { userClient } from "@/core/auth/supabase";
import { loadSettings } from "@/modules/jobs/server/data";
import { WorkspaceScreen } from "@/modules/settings/components/WorkspaceScreen";

const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

/**
 * One workspace: basics, pipeline, payment and rules (DL-1900). Everyone with Manage settings opens
 * it; the payment and job rules are changed by the Owner only (checked by the server and database).
 */
export default async function Page({ params }: { params: Promise<{ id: string }> }) {
  const me = await requireSetting("access.manage_settings", "/settings/workspaces");
  const { id } = await params;
  if (!uuid.test(id)) notFound();
  const s = await loadSettings(await userClient(), me.tenantId);
  return (
    <WorkspaceScreen
      workspaceId={id}
      isOwner={me.isOwner}
      company={{
        autoCancelAt: s.autoCancelAt,
        isCompletionAssignedOnly: s.isCompletionAssignedOnly,
      }}
    />
  );
}
