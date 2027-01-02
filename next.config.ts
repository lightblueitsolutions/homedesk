import type { NextConfig } from "next";
import { withSentryConfig } from "@sentry/nextjs/config";
import { CONSOLE_SERVER_HEADERS } from "./src/core/auth/console-address";
import { reportEnvironment } from "./src/core/monitoring/sentry-options";

// One id per deployment. The running page compares it with what the server now
// reports, which is how the "new update available" banner knows to appear.
const buildId = process.env.VERCEL_GIT_COMMIT_SHA ?? process.env.GITHUB_SHA ?? "local";

// Script files come only from HomeDesk itself (DL-5255). Next.js writes small scripts into the page, so
// scripts in the page are allowed; WebAssembly is for the bill photo reader. Vercel's own comment
// bar loads on test links only, and the development server needs eval.
const scriptSources = [
  "'self'",
  "'unsafe-inline'",
  "'wasm-unsafe-eval'",
  ...(process.env.VERCEL_ENV === "preview" ? ["https://vercel.live"] : []),
  ...(process.env.NODE_ENV === "development" ? ["'unsafe-eval'"] : []),
].join(" ");

const securityHeaders = [
  { key: "X-Content-Type-Options", value: "nosniff" },
  { key: "X-Frame-Options", value: "DENY" },
  { key: "Referrer-Policy", value: "strict-origin-when-cross-origin" },
  { key: "Strict-Transport-Security", value: "max-age=63072000; includeSubDomains" },
  { key: "Permissions-Policy", value: "camera=(self), geolocation=(self), microphone=()" },
  {
    key: "Content-Security-Policy",
    value: `frame-ancestors 'none'; base-uri 'self'; object-src 'none'; form-action 'self'; script-src ${scriptSources}; worker-src 'self' blob:`,
  },
];

const REPORT_FILE_PARTS = [
  "./src/modules/reports/files/fonts/*.ttf",
  "./node_modules/harfbuzzjs/dist/*.wasm",
];

const config: NextConfig = {
  reactStrictMode: true,
  poweredByHeader: false,
  cacheComponents: true,
  partialPrefetching: true,
  env: {
    NEXT_PUBLIC_BUILD_ID: buildId,
    // Error reports' environment: production, preview, staging or development (docs/sentry-setup.md).
    NEXT_PUBLIC_SENTRY_ENVIRONMENT: reportEnvironment(process.env),
  },
  // The PDF writer's two helpers for scripts such as Malayalam and Arabic, and the letters
  // themselves, are read from the disk of the server when a file needs them (DL-5843, DL-5844). They
  // are named here so that they are there, and only for the runs that make files.
  serverExternalPackages: ["harfbuzzjs", "bidi-js"],
  outputFileTracingIncludes: {
    "/api/cron/push": REPORT_FILE_PARTS,
    "/reports/**": REPORT_FILE_PARTS,
    "/today/**": REPORT_FILE_PARTS,
    "/api/matching/**": REPORT_FILE_PARTS,
  },
  // Each page loads only the words its own code uses (DL-5750).
  turbopack: {
    rules: {
      "*.{ts,tsx}": {
        condition: {
          all: [
            "browser",
            { not: "foreign" },
            { path: /^src\// },
            {
              any: [
                { path: /locales\/en\/index\.generated\.ts$/ },
                { not: { content: /^\s*["']use server["']/ } },
              ],
            },
          ],
        },
        loaders: ["./src/core/i18n/page-words.cjs"],
      },
    },
  },
  async rewrites() {
    return {
      // Settings opened by its address goes straight on to its first screen (DL-5745). A move inside
      // the app carries the "rsc" header and keeps to the page.
      beforeFiles: [
        {
          source: "/settings",
          missing: [{ type: "header", key: "rsc" }],
          destination: "/settings/start",
        },
      ],
    };
  },
  async headers() {
    // The Product Admin Console sends its own, stricter set (src/core/auth/console-address.ts).
    const onConsole = [{ type: "host" as const, value: "product\\.admin\\.console\\..*" }];
    return [
      { source: "/:path*", missing: onConsole, headers: securityHeaders },
      { source: "/:path*", has: onConsole, headers: CONSOLE_SERVER_HEADERS },
      {
        // The bill photo reader's files: the folder is named after their version, so they never change.
        source: "/bill-reader/:path*",
        headers: [{ key: "Cache-Control", value: "private, max-age=31536000, immutable" }],
      },
    ];
  },
};

// Source maps go to Sentry only when SENTRY_AUTH_TOKEN is set in the hosting settings; then they are
// uploaded under the commit id and deleted from the public build. Without the token the build is
// exactly as before (docs/sentry-setup.md).
export default process.env.SENTRY_AUTH_TOKEN
  ? withSentryConfig(config, {
      org: process.env.SENTRY_ORG ?? "light-blue-it-solutions",
      project: process.env.SENTRY_PROJECT ?? "homedesk",
      sentryUrl: "https://de.sentry.io/",
      authToken: process.env.SENTRY_AUTH_TOKEN,
      telemetry: false,
      silent: !process.env.CI,
      release: { name: buildId },
      widenClientFileUpload: true,
      sourcemaps: { deleteSourcemapsAfterUpload: true },
      // Start-up is ours (src/instrumentation*.ts); no extra wrapping or tunnels.
      webpack: {
        autoInstrumentServerFunctions: false,
        autoInstrumentMiddleware: false,
        autoInstrumentAppDirectory: false,
        automaticVercelMonitors: false,
      },
    })
  : config;
