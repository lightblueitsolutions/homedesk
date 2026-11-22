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
    { tenantId: access.tenantId, isOwner: access.isOwner, permissions: access.permissions },
    db,
    r.body,
  );
  return reply(result.body, result.status);
}
