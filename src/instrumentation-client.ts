// Browser start-up hook (Next.js). Error reports go to Sentry only when NEXT_PUBLIC_SENTRY_DSN is
// set (standard 6.1 §1.5, DL-3630). The SDK is loaded after the page, on its own, so pages carry no
// extra weight when it is off and none on first load when it is on. No session replay.
const dsn = process.env.NEXT_PUBLIC_SENTRY_DSN;

if (dsn) {
  void Promise.all([import("@sentry/nextjs"), import("@/core/monitoring/sentry-options")]).then(
    ([Sentry, { sentryOptions }]) => {
      Sentry.init(sentryOptions(dsn));
    },
  );
}
