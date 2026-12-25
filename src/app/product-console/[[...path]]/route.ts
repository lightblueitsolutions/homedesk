import type { NextRequest } from "next/server";
import { answerConsole } from "@/modules/console/server/answer";

// The Product Admin Console (standard 8.1 §24), one route for all its plain pages. The gatekeeper
// (src/proxy.ts) sends the console's address here; the console checks the address again itself.
type Context = { params: Promise<{ path?: string[] }> };

const answer = async (request: NextRequest, { params }: Context) =>
  answerConsole(request, (await params).path ?? []);

export { answer as GET, answer as POST };
