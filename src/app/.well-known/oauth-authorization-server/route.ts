import { authorizationServerMetadata } from "@/modules/ai-connector/lib/oauth";
import { aiJson, originOf, preflight } from "@/modules/ai-connector/server/http";

// HomeDesk's sign-in addresses for assistants (RFC 8414).
export function GET(request: Request) {
  return aiJson(authorizationServerMetadata(originOf(request)));
}

export function OPTIONS() {
  return preflight();
}
