import { getAccess } from "@/core/auth/access";
import { reply } from "@/core/auth/route";
import { isSameOrigin } from "@/core/auth/request";
import { userClient } from "@/core/auth/supabase";
import {
  createSupabaseCustomersRepository,
  type SupabaseLike,
} from "@/modules/customers/data/supabase";
import { handleCustomers } from "@/modules/customers/server/handler";

// The customer screens' door to the database. Acts as the signed-in person; never uses the
// server key. Imports can be large (5,000 rows), so the body limit is higher than other routes.
const MAX_BODY = 3 * 1024 * 1024;

export async function POST(request: Request) {
  if (!isSameOrigin(request)) return reply({ error: "forbidden" }, 403);
  const text = await request.text();
  if (text.length > MAX_BODY) return reply({ error: "too_large" }, 413);
  let body: unknown;
  try {
    body = JSON.parse(text);
  } catch {
    return reply({ error: "bad_request" }, 400);
  }
  if (!body || typeof body !== "object" || Array.isArray(body))
    return reply({ error: "bad_request" }, 400);
  const access = await getAccess();
  if (!access || access.kind !== "staff") return reply({ error: "signed_out" }, 401);
  const db = (await userClient()) as unknown as SupabaseLike;
  const result = await handleCustomers(
    { tenantId: access.tenantId, isOwner: access.isOwner, permissions: access.permissions },
    createSupabaseCustomersRepository(db, access.tenantId),
    body as Record<string, unknown>,
  );
  return reply(result.body, result.status);
}
