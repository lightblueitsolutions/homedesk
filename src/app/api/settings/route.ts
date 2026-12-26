import { getAccess } from "@/core/auth/access";
import { readRequest, reply } from "@/core/auth/route";
import { userClient } from "@/core/auth/supabase";
import { handleSettings, type Db } from "@/modules/settings/server/handler";

// The settings screens' door to the database. Acts as the signed-in person; never uses the server key.
export async function POST(request: Request) {
  const r = await readRequest(request);
  if (!r.ok) return r.response;
  const access = await getAccess();
  if (!access || access.kind !== "staff") return reply({ error: "signed_out" }, 401);
  const db = (await userClient()) as unknown as Db;
  const result = await handleSettings(
    {
      tenantId: access.tenantId,
      isOwner: access.isOwner,
      permissions: access.permissions,
      branchIds: access.branchIds,
    },
    db,
    r.body,
  );
  // A refused change is written to the server log with only its kind (no names, numbers or
  // values), so a "could not be saved" a person reports can be traced (DL-5102).
  if (result.status >= 400 && result.status !== 401) {
    console.warn(
      JSON.stringify({
        where: "api/settings",
        op: typeof r.body.op === "string" ? r.body.op.slice(0, 30) : null,
        table: typeof r.body.table === "string" ? r.body.table.slice(0, 40) : null,
        status: result.status,
        error: result.body.error ?? null,
      }),
    );
  }
  return reply(result.body, result.status);
}
