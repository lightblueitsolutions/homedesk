import "server-only";
import { serverKeyClient } from "@/core/auth/supabase";

export interface AiClient {
  client_id: string;
  client_name: string;
  redirect_uris: string[];
}

/** A registered assistant, or null. */
export async function loadClient(clientId: string): Promise<AiClient | null> {
  const { data, error } = await serverKeyClient().rpc("ai_client", { p_client_id: clientId });
  if (error || !data) return null;
  return data as AiClient;
}
