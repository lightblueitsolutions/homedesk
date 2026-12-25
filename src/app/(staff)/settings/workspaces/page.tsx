import { userClient } from "@/core/auth/supabase";
import { requireSetting } from "@/modules/settings/server/frame";
import { WorkspacesScreen } from "@/modules/settings/components/WorkspacesScreen";

export default async function Page() {
  const me = await requireSetting("access.manage_settings", "/settings/workspaces");
  // Only someone who sees every branch can be told that a workspace is on at none of them.
  const seesAll = me.isOwner || Boolean(me.permissions["access.all_branches"]);
  const on = seesAll
    ? await (
        await userClient()
      )
        .from("branch_workspaces")
        .select("workspace_id, branches!inner(is_active)")
        .eq("is_enabled", true)
        .eq("branches.is_active", true)
    : null;
  return (
    <WorkspacesScreen
      maySwitchOn={me.isOwner}
      offeredIds={
        on && !on.error ? [...new Set((on.data ?? []).map((r) => String(r.workspace_id)))] : null
      }
    />
  );
}
