// Server start-up hook (Next.js). Error reports go to Sentry only when SENTRY_DSN is set in the
// hosting settings (standard 6.1 §1.5, DL-3630); without it the SDK is never even loaded.
import type { Instrumentation } from "next";

const dsn = process.env.SENTRY_DSN;

export async function register() {
  if (!dsn) return;
  const Sentry = await import("@sentry/nextjs");
  const { sentryOptions } = await import("@/core/monitoring/sentry-options");
  Sentry.init(sentryOptions(dsn));
}

export const onRequestError: Instrumentation.onRequestError = async (...args) => {
  if (!dsn) return;
  const Sentry = await import("@sentry/nextjs");
  Sentry.captureRequestError(...args);
};
