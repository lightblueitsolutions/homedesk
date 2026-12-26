import { userClient } from "@/core/auth/supabase";
import { MayChange } from "@/core/ui/may-change";
import { maySetting } from "@/core/permissions/settings-access";
import { requireScreen } from "@/modules/settings/server/frame";
import { WorkspacesScreen } from "@/modules/settings/components/WorkspacesScreen";

export default async function Page() {
  const me = await requireScreen("workspaces", "/settings/workspaces");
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
    <MayChange ok={maySetting(me, "workspaces", "manage")}>
      <WorkspacesScreen
        maySwitchOn={me.isOwner}
        offeredIds={
          on && !on.error ? [...new Set((on.data ?? []).map((r) => String(r.workspace_id)))] : null
        }
      />
    </MayChange>
  );
}
