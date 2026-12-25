// Error reports to Sentry (standard 6.1 §1.5, DL-3630). Nothing is sent unless the DSN is set in the
// hosting settings (SENTRY_DSN on the server, NEXT_PUBLIC_SENTRY_DSN in the browser); the owner adds
// it. Reports never carry request bodies, cookies, headers, query strings, names, emails or phone
// numbers, and session replay is never switched on.
import type { ErrorEvent, Event } from "@sentry/nextjs";

/** A speed record (transaction) as Sentry sends it. */
type TransactionEvent = Event & { type: "transaction" };

const EMAIL = /[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}/gi;
// Phone-like runs: optional +, then 7 or more digits with spaces, dots or dashes between.
const PHONE = /\+?\d[\d\s().-]{6,}\d/g;

/** Removes emails and phone numbers from a piece of text. */
export function scrubText(text: string): string;
export function scrubText(text: string | undefined): string | undefined;
export function scrubText(text: string | undefined): string | undefined {
  if (!text) return text;
  return text.replace(EMAIL, "[email]").replace(PHONE, "[number]");
}

function stripQuery(url: string | undefined): string | undefined {
  if (!url) return url;
  const i = url.search(/[?#]/);
  return i === -1 ? url : url.slice(0, i);
}

/** Cuts everything after ? or # from every web address inside a piece of text, then scrubs it. */
function scrubUrlsInText(text: string | undefined): string | undefined {
  if (!text) return text;
  return scrubText(text.replace(/([^\s?#]*)[?#][^\s]*/g, "$1"));
}

// The only facts a timed step (span) may keep: what kind of call it was and how it ended.
const SPAN_DATA_KEEP = new Set([
  "http.method",
  "http.request.method",
  "http.response.status_code",
  "http.status_code",
  "sentry.op",
  "sentry.origin",
  "sentry.source",
  "sentry.sample_rate",
  "server.address",
  "url",
  "http.url",
]);

function scrubSpanData<T extends Record<string, unknown>>(data: T | undefined): T | undefined {
  if (!data) return data;
  const out: Record<string, unknown> = {};
  for (const [k, v] of Object.entries(data)) {
    if (!SPAN_DATA_KEEP.has(k)) continue;
    out[k] = typeof v === "string" && (k === "url" || k === "http.url") ? stripQuery(v) : v;
  }
  return out as T;
}

// The only labels a report may carry beyond the SDK's own: the company's internal id and the role.
const TAG_KEEP =
  /^(tenant_id|role|runtime|environment|release|transaction|level|url|browser.*|os.*|device.*|handled|mechanism)$/;

function scrubTags(tags: ErrorEvent["tags"]): ErrorEvent["tags"] {
  if (!tags) return tags;
  const out: NonNullable<ErrorEvent["tags"]> = {};
  for (const [k, v] of Object.entries(tags)) {
    if (TAG_KEEP.test(k)) out[k] = typeof v === "string" ? scrubUrlsInText(v) : v;
  }
  return out;
}

/** Labels for reports: the company's internal id and the person's role, never a name or number. */
export function reportTags(input: {
  tenantId?: string | null;
  role?: string | null;
}): Record<string, string> {
  const tags: Record<string, string> = {};
  if (input.tenantId) tags.tenant_id = input.tenantId;
  if (input.role) tags.role = scrubText(input.role).slice(0, 40);
  return tags;
}

/** Runs on every report before it leaves: keeps what helps find the fault, nothing about people. */
export function scrubEvent(event: ErrorEvent): ErrorEvent | null {
  if (event.request) {
    event.request = { method: event.request.method, url: stripQuery(event.request.url) };
  }
  // Only the signed-in person's internal id, never a name, email or address.
  event.user = event.user?.id ? { id: String(event.user.id) } : undefined;
  delete event.extra;
  event.tags = scrubTags(event.tags);
  if (event.transaction) event.transaction = scrubUrlsInText(event.transaction);
  if (event.message) event.message = scrubText(event.message);
  for (const ex of event.exception?.values ?? []) {
    if (ex.value) ex.value = scrubText(ex.value);
    // Never local variables or source lines around a frame: they can hold anything.
    for (const frame of ex.stacktrace?.frames ?? []) {
      delete frame.vars;
      delete frame.pre_context;
      delete frame.context_line;
      delete frame.post_context;
    }
  }
  if (event.contexts) {
    delete event.contexts.response;
    delete event.contexts.state;
  }
  if (event.breadcrumbs) {
    event.breadcrumbs = event.breadcrumbs.map((b) => ({
      ...b,
      message: scrubText(b.message),
      data: b.data?.url
        ? { url: stripQuery(String(b.data.url)), status_code: b.data.status_code }
        : undefined,
    }));
  }
  return event;
}

/**
 * Runs on every speed record (transaction) before it leaves. Speed records list each call the page
 * made, and a database call's address can hold a searched phone number after the "?", so every
 * address loses its query part and each step keeps only its kind and result.
 */
export function scrubTransaction(event: TransactionEvent): TransactionEvent | null {
  if (event.request) {
    event.request = { method: event.request.method, url: stripQuery(event.request.url) };
  }
  event.user = event.user?.id ? { id: String(event.user.id) } : undefined;
  delete event.extra;
  event.tags = scrubTags(event.tags);
  if (event.transaction) event.transaction = scrubUrlsInText(event.transaction);
  if (event.contexts?.trace) {
    event.contexts.trace.data = scrubSpanData(event.contexts.trace.data);
  }
  delete event.breadcrumbs;
  event.spans = event.spans?.map((span) => ({
    ...span,
    description: scrubUrlsInText(span.description),
    data: scrubSpanData(span.data) ?? {},
  }));
  return event;
}

/**
 * Which environment a report belongs to. SENTRY_ENVIRONMENT wins when set. A preview built from
 * the main branch is "staging" (that is what main becomes once production moves to a release
 * branch); otherwise Vercel's own "production" or "preview", and "development" on a laptop.
 */
export function reportEnvironment(env: Record<string, string | undefined>): string {
  if (env.SENTRY_ENVIRONMENT) return env.SENTRY_ENVIRONMENT;
  const vercel = env.VERCEL_ENV;
  if (vercel === "preview" && env.VERCEL_GIT_COMMIT_REF === "main") return "staging";
  return vercel ?? "development";
}

function rate(value: string | undefined, fallback: number): number {
  const n = Number(value);
  return Number.isFinite(n) && n >= 0 && n <= 1 ? n : fallback;
}

/** The same options on the server and in the browser. */
export function sentryOptions(dsn: string) {
  return {
    dsn,
    // Fixed at build time in next.config.ts, so the browser and the server agree.
    environment: process.env.NEXT_PUBLIC_SENTRY_ENVIRONMENT ?? "development",
    // The git commit the build came from (next.config.ts), the same name source maps upload under.
    release: process.env.NEXT_PUBLIC_BUILD_ID,
    // SDK 11 collects user details, IP address, cookies, headers, bodies, query strings and local
    // variables unless told not to (the old sendDefaultPii switch is gone). Everything off.
    dataCollection: {
      userInfo: false,
      cookies: false,
      httpHeaders: false,
      httpBodies: [],
      urlQueryParams: false,
      graphQL: { document: false, variables: false },
      genAI: { inputs: false, outputs: false },
      mcp: { inputs: false, outputs: false },
      databaseQueryData: false,
      queues: false,
      stackFrameVariables: false,
      frameContextLines: 0,
    },
    // One request in twenty timed by default, to stay inside the free plan;
    // NEXT_PUBLIC_SENTRY_TRACES_SAMPLE_RATE (0 to 1) changes it.
    tracesSampleRate: rate(process.env.NEXT_PUBLIC_SENTRY_TRACES_SAMPLE_RATE, 0.05),
    // Session replay stays off (standard 6.1 §1.5).
    replaysSessionSampleRate: 0,
    replaysOnErrorSampleRate: 0,
    beforeSend: scrubEvent,
    // SDK 11 sends speed records piece by piece unless told otherwise, and then passes the line below
    // by: emails, phone numbers and link codes would leave uncleaned.
    traceLifecycle: "static" as const,
    beforeSendTransaction: scrubTransaction,
    beforeBreadcrumb(crumb: { category?: string; message?: string }) {
      // Console lines can hold anything a developer printed: drop them.
      if (crumb.category === "console") return null;
      return crumb;
    },
  };
}
