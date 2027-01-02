import { NextResponse, type NextRequest } from "next/server";
import { createServerClient } from "@supabase/ssr";
import { routeModule } from "@/core/nav/modules";
import {
  CONSOLE_PATH,
  consoleNotFound,
  isConsoleHost,
  isConsolePath,
} from "@/core/auth/console-address";
import { forget, mayUseMemory, memoryKey, recall, remember } from "@/core/auth/session-cache";
import { isDriverAppAgent, isDriverAppPath } from "@/modules/driver-app/model";
import { isSuspendedCompanySession, suspendedMayOpen } from "@/core/auth/suspended-gate";
import {
  CONNECT_COOKIE,
  LANDING_PATHS,
  validAuthorizationId,
} from "@/modules/ai-assistant/lib/connect";

// Runs before every page and route (Next.js "proxy"). It keeps the sign-in cookies fresh and sends
// people to the right place: signed out -> sign-in; waiting for an email code -> code screen;
// ended, idle or unknown session -> signed out with the reason. This is the first gate only: every
// page and route checks access on the server again, and the database checks every row.

const PUBLIC = [
  /^\/sign-in$/,
  // The privacy notice and the terms: plain text for everyone (DL-5385).
  /^\/(privacy|terms)$/,
  /^\/sign-in\/email-code$/,
  /^\/link\/[A-Za-z0-9_-]+$/,
  /^\/platform\/sign-in$/,
  /^\/api\/version$/,
  // The outside uptime check (DL-5214): says only whether the service is well.
  /^\/api\/health$/,
  /^\/api\/auth\/sign-in$/,
  /^\/api\/auth\/code-only\/(start|verify)$/,
  /^\/api\/auth\/link$/,
  // Supabase Auth's Send Email Hook (DL-3850): called by Supabase, checks the hook secret itself.
  /^\/api\/auth\/send-email$/,
  // The scheduled file-removal job: no one is signed in; the route checks CRON_SECRET itself.
  /^\/api\/cron\/file-removals$/,
  // The nightly backup (DL-5230): the route checks CRON_SECRET itself.
  /^\/api\/cron\/backup$/,
  // Failed and late scheduled jobs (DL-5213): the route checks CRON_SECRET itself.
  /^\/api\/cron\/job-health$/,
  // The customer's tracking page and its refresh (field module): a random code, no sign-in.
  /^\/t\/[A-Za-z0-9_-]{22,64}$/,
  /^\/api\/track\/[A-Za-z0-9_-]{22,64}$/,
  // Messaging (T10): the customer's rating page and its submit (a random code, no sign-in), the
  // scheduled push run (checks CRON_SECRET itself), and the page script that shows pushes.
  /^\/r\/[A-Za-z0-9_-]{20,64}$/,
  /^\/api\/rate\/[A-Za-z0-9_-]{20,64}$/,
  /^\/api\/cron\/push$/,
  // Booking link (Phase 3 section 9.1, DL-1441): the customer's page and its calls (the link
  // code, then a one-time code by SMS; no staff sign-in).
  /^\/b\/[A-Za-z0-9_-]{16,64}$/,
  /^\/api\/b\/[A-Za-z0-9_-]{16,64}\/(send|verify|info|slots|submit|photo)$/,
  // Customer location by link (DL-1201): the customer's page and its save (a random code, no sign-in).
  /^\/l\/[A-Za-z0-9_-]{40,64}$/,
  /^\/api\/l\/[A-Za-z0-9_-]{40,64}$/,
  // Memberships: the customer's read-only wallet page (a random 7-day code, no sign-in).
  /^\/w\/[A-Za-z0-9_-]{40,64}$/,
  /^\/sw\.js$/,
  // Offline mode (Phase 3 section 15): the empty offline screen the page script keeps. It holds no
  // data: the phone fills it from its own store.
  /^\/offline$/,
  // AI Assistant (standard 6.1 §22.1): the one connector link and the OAuth documents that point
  // AI apps to Supabase's OAuth server. Each checks its own token; none reads a sign-in cookie.
  // The old November link only answers that it has moved.
  /^\/connect-ai$/,
  /^\/\.well-known\/oauth-(authorization-server|protected-resource)(\/connect-ai|\/auth\/v1)?$/,
  /^\/api\/mcp$/,
  // Android driver app (DL-4204, DL-4210): the privacy policy (Google Play needs a public link) and
  // the background tracker's upload, which checks its own signed upload pass on every call.
  /^\/privacy$/,
  /^\/api\/driver-app\/points$/,
];
const CODE = [
  /^\/sign-in\/code$/,
  /^\/platform\/sign-in\/code$/,
  /^\/api\/auth\/code(\/resend)?$/,
  // The two-factor second step (standard 6.1 §5.7, DL-3120..3149).
  /^\/api\/auth\/two-factor\/(app|setup|backup|use-email|use-app)$/,
];
// A session whose manager asked for a new password (standard 5.2, DL-2880) may open only these.
const NEW_PASSWORD = [
  /^\/sign-in\/new-password$/,
  /^\/api\/auth\/new-password$/,
  /^\/api\/auth\/sign-out$/,
  /^\/api\/auth\/heartbeat$/,
];

type SessionState = {
  status: "live" | "needs_code" | "needs_password" | "ended" | "idle" | "unknown";
  ended_reason?: string | null;
  kind?: "staff" | "platform";
  /** Switchable modules that are off in the company's plan (Phase 4 section 6.4). */
  modules_off?: string[];
  /** The Owner of a company scheduled for removal: only the full download is left (DL-1529). */
  export_only?: boolean;
  /** The company's subscription state (Phase 4 section 7). */
  company_status?: string | null;
};

const SUPER_ADMIN_ONLY = [/^\/platform\/(users|sms|onboard)(\/|$)/];

const EXPORT_ONLY = [/^\/export$/, /^\/api\/export\/company$/, /^\/api\/auth\//];

export async function proxy(request: NextRequest) {
  const url = process.env.NEXT_PUBLIC_SUPABASE_URL;
  const key = process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY;
  const path = request.nextUrl.pathname;
  // Before anything else (standard 8.1 §24.1): every path on the console's address goes to the
  // console alone, and the console's own pages do not exist on any other address.
  if (isConsoleHost(request.headers.get("host"))) {
    if (!["GET", "HEAD", "POST"].includes(request.method)) return consoleNotFound();
    const inside = request.nextUrl.clone();
    inside.pathname = path === "/" ? CONSOLE_PATH : `${CONSOLE_PATH}${path}`;
    return NextResponse.rewrite(inside);
  }
  if (isConsolePath(path)) return consoleNotFound();
  const isPublic = PUBLIC.some((r) => r.test(path));
  if (!url || !key) {
    // Not configured (for example a build check): only the public pages make sense.
    return isPublic ? NextResponse.next() : redirectTo(request, signInPath(path));
  }

  let response = NextResponse.next({ request });
  const secure = process.env.NODE_ENV === "production";
  const supabase = createServerClient(url, key, {
    cookieOptions: { httpOnly: true, sameSite: "lax", secure, path: "/" },
    cookies: {
      getAll: () => request.cookies.getAll(),
      setAll: (list) => {
        for (const c of list) request.cookies.set(c.name, c.value);
        response = NextResponse.next({ request });
        for (const c of list)
          response.cookies.set(c.name, c.value, {
            ...c.options,
            httpOnly: true,
            sameSite: "lax",
            secure,
          });
      },
    },
  });

  const { data } = await supabase.auth.getClaims();
  const signedIn = Boolean(data?.claims);
  if (isPublic) return response;

  const isApi = path.startsWith("/api/");
  if (!signedIn) {
    return isApi ? json(401) : redirectTo(request, signInPath(path), path);
  }

  // A live answer may be remembered for up to a minute for in-app requests (DL-2834); full page
  // loads and saves always ask the database.
  const memKey = memoryKey(data?.claims as { sub?: unknown; session_id?: unknown } | undefined);
  const useMemory =
    memKey !== null &&
    mayUseMemory({
      method: request.method,
      headers: request.headers,
      isApi,
      switchable: routeModule(path) !== null,
    });
  let s = useMemory ? (recall(memKey!) as SessionState | null) : null;
  if (!s) {
    const { data: state, error } = await supabase.rpc("my_session");
    s = (state ?? { status: "unknown" }) as SessionState;
    if (memKey) {
      if (!error && state) remember(memKey, s);
      else forget(memKey);
    }
  }
  const isCodeStep = CODE.some((r) => r.test(path));

  if (s.status === "needs_code") {
    if (isCodeStep) return response;
    return isApi
      ? json(401)
      : redirectTo(request, s.kind === "platform" ? "/platform/sign-in/code" : "/sign-in/code");
  }
  const isNewPasswordStep = NEW_PASSWORD.some((r) => r.test(path));
  if (s.status === "needs_password") {
    if (isNewPasswordStep) return response;
    return isApi ? json(401) : redirectTo(request, "/sign-in/new-password");
  }
  // A suspended company's people may sign in but open only the "Subscription suspended" page and
  // sign out (standard 6.1 section 2.6, DL-3360). The page asks the database again itself.
  if (isSuspendedCompanySession(s)) {
    if (suspendedMayOpen(path)) return response;
    // Only a session that is otherwise in good standing gets the page; any other is signed out below.
    const { data: page } = await supabase.rpc("my_suspended_company");
    if (page) return isApi ? json(401, "company_suspended") : redirectTo(request, "/suspended");
  }
  if (s.status !== "live") {
    await supabase.auth.signOut({ scope: "local" });
    const reason = s.status === "idle" ? "idle" : (s.ended_reason ?? "ended");
    const target = `${s.kind === "platform" || path.startsWith("/platform") ? "/platform/sign-in" : "/sign-in"}?reason=${encodeURIComponent(reason)}`;
    const out = isApi ? json(401) : redirectTo(request, target);
    for (const c of response.cookies.getAll()) out.cookies.set(c);
    return out;
  }

  // Live. Keep each kind of person on their own side.
  if ((isCodeStep || path === "/sign-in/new-password") && !isApi)
    return redirectTo(request, s.kind === "platform" ? "/platform" : "/");
  // A company scheduled for removal: its Owner may only download the company's data (DL-1529).
  if (s.export_only && !EXPORT_ONLY.some((r) => r.test(path))) {
    return isApi ? json(403) : redirectTo(request, "/export");
  }
  const onPlatform =
    path === "/platform" || path.startsWith("/platform/") || path.startsWith("/api/platform/");
  // The staff account actions route serves the Owner's screens and the super admin's tenant page
  // (Phase 4 "Owner account actions"); it checks the caller itself and the database checks again.
  const sharedApi = path.startsWith("/api/access/staff/");
  // The AI connect page tells HomeDesk's own staff, in plain words, that they cannot connect.
  const connectPage = path === "/connect-ai/allow";
  if (
    s.kind === "platform" &&
    !onPlatform &&
    !sharedApi &&
    !connectPage &&
    !path.startsWith("/api/auth/")
  ) {
    return isApi ? json(403) : redirectTo(request, "/platform");
  }
  if (s.kind === "staff" && onPlatform) {
    return isApi ? json(403) : redirectTo(request, "/");
  }
  // Inside the Android driver app only the driver screens open (DL-4202). This only shapes what the
  // app shows; every page still checks access itself.
  if (
    s.kind === "staff" &&
    !isApi &&
    isDriverAppAgent(request.headers.get("user-agent")) &&
    !isDriverAppPath(path)
  ) {
    return redirectTo(request, "/field");
  }
  // Super admin only pages: Support is sent back to the tenant list here, with a real redirect,
  // because pages now stream behind a loading screen (DL-2830). The pages check again themselves.
  if (s.kind === "platform" && !isApi && SUPER_ADMIN_ONLY.some((r) => r.test(path))) {
    const { data: who } = await supabase.rpc("my_access");
    if ((who as { platform_role?: string } | null)?.platform_role !== "super_admin") {
      return redirectTo(request, "/platform");
    }
  }
  // An AI app's connect request that waited through the sign-in (and its email code, which lands
  // on the home page): go on to the connect page (standard 6.1 §22.2).
  const pendingConnect = request.cookies.get(CONNECT_COOKIE)?.value;
  if (
    s.kind === "staff" &&
    !isApi &&
    request.method === "GET" &&
    LANDING_PATHS.includes(path) &&
    validAuthorizationId(pendingConnect)
  ) {
    // Once only: the request goes in the address, and the cookie that kept it is removed.
    const out = redirectTo(request, `/connect-ai/allow?authorization_id=${pendingConnect}`);
    for (const c of response.cookies.getAll()) out.cookies.set(c);
    out.cookies.delete(CONNECT_COOKIE);
    return out;
  }
  // A module that is off in the company's plan: its pages and their actions are closed (the
  // database also refuses changes to its records).
  const mod = s.kind === "staff" ? routeModule(path) : null;
  if (mod && (s.modules_off ?? []).includes(mod)) {
    return isApi ? json(403) : redirectTo(request, "/?module=off");
  }
  return response;
}

function signInPath(path: string): string {
  return path.startsWith("/platform") ? "/platform/sign-in" : "/sign-in";
}

function redirectTo(request: NextRequest, target: string, from?: string) {
  const dest = new URL(target, request.url);
  if (from && from !== "/" && !from.startsWith("/api/")) dest.searchParams.set("next", from);
  return NextResponse.redirect(dest, 303);
}

function json(status: number, error = status === 401 ? "signed_out" : "forbidden") {
  return NextResponse.json({ error }, { status });
}

export const config = {
  matcher: [
    // The console's address (src/core/auth/console-address.ts): every path, fixed files included.
    { source: "/:path*", has: [{ type: "host", value: "product\\.admin\\.console\\..*" }] },
    "/((?!_next/static|_next/image|brand/|fonts/|favicon|manifest|.*\\.(?:svg|png|jpg|woff2)$).*)",
  ],
};
