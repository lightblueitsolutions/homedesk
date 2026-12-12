// Error reports to Sentry (standard 6.1 §1.5, DL-3630). Nothing is sent unless the DSN is set in the
// hosting settings (SENTRY_DSN on the server, NEXT_PUBLIC_SENTRY_DSN in the browser); the owner adds
// it. Reports never carry request bodies, cookies, headers, query strings, names, emails or phone
// numbers, and session replay is never switched on.
import type { ErrorEvent } from "@sentry/nextjs";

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

/** Runs on every report before it leaves: keeps what helps find the fault, nothing about people. */
export function scrubEvent(event: ErrorEvent): ErrorEvent | null {
  if (event.request) {
    event.request = { method: event.request.method, url: stripQuery(event.request.url) };
  }
  // Only the signed-in person's internal id, never a name, email or address.
  event.user = event.user?.id ? { id: String(event.user.id) } : undefined;
  delete event.extra;
  if (event.message) event.message = scrubText(event.message);
  for (const ex of event.exception?.values ?? []) {
    if (ex.value) ex.value = scrubText(ex.value);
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

function rate(value: string | undefined, fallback: number): number {
  const n = Number(value);
  return Number.isFinite(n) && n >= 0 && n <= 1 ? n : fallback;
}

/** The same options on the server and in the browser. */
export function sentryOptions(dsn: string) {
  return {
    dsn,
    environment: process.env.NEXT_PUBLIC_VERCEL_ENV ?? process.env.VERCEL_ENV ?? "development",
    release: process.env.NEXT_PUBLIC_BUILD_ID,
    sendDefaultPii: false,
    // A tenth of requests timed by default; SENTRY_TRACES_SAMPLE_RATE (0 to 1) changes it.
    tracesSampleRate: rate(process.env.NEXT_PUBLIC_SENTRY_TRACES_SAMPLE_RATE, 0.1),
    // Session replay stays off (standard 6.1 §1.5).
    replaysSessionSampleRate: 0,
    replaysOnErrorSampleRate: 0,
    beforeSend: scrubEvent,
    beforeBreadcrumb(crumb: { category?: string; message?: string }) {
      // Console lines can hold anything a developer printed: drop them.
      if (crumb.category === "console") return null;
      return crumb;
    },
  };
}
