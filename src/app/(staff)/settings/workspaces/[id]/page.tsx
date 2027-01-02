import { notFound } from "next/navigation";
import { MayChange } from "@/core/ui/may-change";
import { maySetting } from "@/core/permissions/settings-access";
import { requireScreen } from "@/modules/settings/server/frame";

import { userClient } from "@/core/auth/supabase";
import { loadSettingsToChange } from "@/modules/jobs/server/data";
import { WorkspaceScreen } from "@/modules/settings/components/WorkspaceScreen";

const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

/**
 * One workspace: basics, pipeline, payment and rules (DL-1900). Everyone with Manage settings opens
 * it; the payment and job rules are changed by the Owner only (checked by the server and database).
 */
export default async function Page({ params }: { params: Promise<{ id: string }> }) {
  const me = await requireScreen("workspaces", "/settings/workspaces");
  const { id } = await params;
  if (!uuid.test(id)) notFound();
  const s = await loadSettingsToChange(await userClient(), me.tenantId);
  return (
    <MayChange ok={maySetting(me, "workspaces", "manage")}>
      <WorkspaceScreen
        workspaceId={id}
        isOwner={me.isOwner}
        mayStages={maySetting(me, "stages", "manage")}
        company={{
          autoCancelAt: s.autoCancelAt,
          isCompletionAssignedOnly: s.isCompletionAssignedOnly,
        }}
      />
    </MayChange>
  );
}
