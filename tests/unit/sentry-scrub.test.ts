import { describe, expect, it } from "vitest";
import type { ErrorEvent } from "@sentry/nextjs";
import * as Sentry from "@sentry/nextjs";
import { createTransport } from "@sentry/core";
import {
  reportEnvironment,
  reportTags,
  scrubEvent,
  scrubText,
  scrubTransaction,
  sentryOptions,
} from "@/core/monitoring/sentry-options";

describe("Sentry reports carry no personal data (standard 6.1 §1.5)", () => {
  it("removes emails and phone numbers from text", () => {
    expect(scrubText("Call +91 98765 43210 or mail asha@example.com")).toBe(
      "Call [number] or mail [email]",
    );
    expect(scrubText("Order PD-000123 failed")).toBe("Order PD-000123 failed");
  });

  it("keeps only method and path of the request, and only the person's id", () => {
    const event = {
      type: undefined,
      message: "Saved for 9876543210",
      request: {
        method: "POST",
        url: "https://app.example/jobs/new?phone=9876543210",
        data: { name: "Asha", mobile: "9876543210" },
        cookies: { "sb-access-token": "secret" },
        headers: { authorization: "Bearer secret" },
        query_string: "phone=9876543210",
      },
      user: { id: "u-1", email: "asha@example.com", username: "asha", ip_address: "1.2.3.4" },
      extra: { body: "anything" },
      exception: {
        values: [
          {
            type: "Error",
            value: "No customer with mobile +919876543210",
            stacktrace: {
              frames: [
                {
                  filename: "a.ts",
                  vars: { mobile: "9876543210" },
                  context_line: "const mobile = '9876543210'",
                },
              ],
            },
          },
        ],
      },
      contexts: { response: { headers: { "set-cookie": "secret" } } },
      breadcrumbs: [
        {
          category: "fetch",
          data: { url: "/api/x?mobile=98765", method: "GET", status_code: 500 },
        },
        { category: "ui.click", message: "asha@example.com" },
      ],
    } as unknown as ErrorEvent;
    const out = scrubEvent(event)!;
    expect(out.request).toEqual({ method: "POST", url: "https://app.example/jobs/new" });
    expect(out.user).toEqual({ id: "u-1" });
    expect(out.extra).toBeUndefined();
    expect(out.message).toBe("Saved for [number]");
    expect(out.exception?.values?.[0]?.value).toBe("No customer with mobile [number]");
    expect(out.breadcrumbs?.[0]?.data).toEqual({ url: "/api/x", status_code: 500 });
    expect(out.breadcrumbs?.[1]?.message).toBe("[email]");
    expect(JSON.stringify(out)).not.toMatch(/Asha|secret|9876543210|asha@/);
  });

  it("never switches on session replay or default personal data", () => {
    const o = sentryOptions("https://key@o0.ingest.sentry.io/0");
    // SDK 11: every data-collection switch off (IP address, cookies, headers, bodies, variables).
    expect(o.dataCollection.userInfo).toBe(false);
    expect(o.dataCollection.cookies).toBe(false);
    expect(o.dataCollection.httpHeaders).toBe(false);
    expect(o.dataCollection.httpBodies).toEqual([]);
    expect(o.dataCollection.urlQueryParams).toBe(false);
    expect(o.dataCollection.stackFrameVariables).toBe(false);
    expect(o.dataCollection.databaseQueryData).toBe(false);
    expect(o.replaysSessionSampleRate).toBe(0);
    expect(o.replaysOnErrorSampleRate).toBe(0);
    expect(o.beforeBreadcrumb({ category: "console", message: "x" })).toBeNull();
  });

  it("strips searched numbers out of speed records (Supabase call addresses)", () => {
    const event = {
      type: "transaction",
      transaction: "GET /customers?q=9876543210",
      request: {
        method: "GET",
        url: "https://app.example/customers?q=9876543210",
        cookies: { a: "secret" },
      },
      user: { id: "u-1", email: "asha@example.com" },
      extra: { anything: "x" },
      tags: { tenant_id: "t-1", role: "owner", customer_name: "Asha" },
      contexts: {
        trace: {
          trace_id: "a",
          span_id: "b",
          data: { "http.query": "phone=eq.9876543210", "sentry.op": "http.server" },
        },
      },
      breadcrumbs: [{ message: "asha@example.com" }],
      spans: [
        {
          span_id: "c",
          trace_id: "a",
          start_timestamp: 0,
          description:
            "GET https://x.supabase.co/rest/v1/customers?phone=eq.%2B919876543210&select=*",
          data: {
            url: "https://x.supabase.co/rest/v1/customers?phone=eq.9876543210",
            "http.query": "?phone=eq.9876543210",
            "http.response.status_code": 200,
            "db.statement": "select * from customers where phone = '9876543210'",
          },
        },
      ],
    } as unknown as Parameters<typeof scrubTransaction>[0];
    const out = scrubTransaction(event)!;
    expect(out.request).toEqual({ method: "GET", url: "https://app.example/customers" });
    expect(out.transaction).toBe("GET /customers");
    expect(out.tags).toEqual({ tenant_id: "t-1", role: "owner" });
    expect(out.spans?.[0]?.description).toBe("GET https://x.supabase.co/rest/v1/customers");
    expect(out.spans?.[0]?.data).toEqual({
      url: "https://x.supabase.co/rest/v1/customers",
      "http.response.status_code": 200,
    });
    expect(out.contexts?.trace?.data).toEqual({ "sentry.op": "http.server" });
    expect(JSON.stringify(out)).not.toMatch(/Asha|secret|9876543210|asha@|phone/);
  });

  it("labels reports only with the company id and role", () => {
    expect(reportTags({ tenantId: "t-1", role: "Pharmacist" })).toEqual({
      tenant_id: "t-1",
      role: "Pharmacist",
    });
    expect(reportTags({ role: "Call 9876543210" })).toEqual({ role: "Call [number]" });
    expect(reportTags({})).toEqual({});
  });

  it("names the environment: production, preview, staging (main previews) or development", () => {
    expect(reportEnvironment({ VERCEL_ENV: "production", VERCEL_GIT_COMMIT_REF: "main" })).toBe(
      "production",
    );
    expect(reportEnvironment({ VERCEL_ENV: "preview", VERCEL_GIT_COMMIT_REF: "main" })).toBe(
      "staging",
    );
    expect(reportEnvironment({ VERCEL_ENV: "preview", VERCEL_GIT_COMMIT_REF: "claude/x" })).toBe(
      "preview",
    );
    expect(reportEnvironment({})).toBe("development");
    expect(reportEnvironment({ SENTRY_ENVIRONMENT: "staging", VERCEL_ENV: "production" })).toBe(
      "staging",
    );
  });

  // The filter is only asked when speed records leave as a whole (SDK 11 sends them piece by piece by
  // default and then ignores it), so this looks at what is really sent.
  it("cleans a speed record on its way out", async () => {
    const sent: string[] = [];
    const dsn = "https://key@o0.ingest.sentry.io/0";
    Sentry.getCurrentScope().setClient(undefined);
    Sentry.init({
      ...sentryOptions(dsn),
      tracesSampleRate: 1,
      transport: (options: Parameters<typeof createTransport>[0]) =>
        createTransport(options, async (request) => {
          sent.push(
            typeof request.body === "string"
              ? request.body
              : new TextDecoder().decode(request.body),
          );
          return { statusCode: 200 };
        }),
    });
    Sentry.startSpan(
      // Named after the address, as the SDK does when it does not know the page.
      {
        name: "GET /customers?phone=9876543210",
        op: "http.server",
        attributes: { "sentry.segment.name.source": "url" },
      },
      () =>
        Sentry.startSpan({ name: "GET https://x.example/rest?email=asha@example.com" }, () => null),
    );
    await Sentry.flush(2000);
    Sentry.getCurrentScope().setClient(undefined);
    expect(sent.join("")).toContain("GET /customers");
    expect(sent.join("")).not.toMatch(/9876543210|asha@|phone=/);
  });

  it("keeps speed sampling low by default to stay in the free plan", () => {
    const o = sentryOptions("https://key@o0.ingest.sentry.io/0");
    expect(o.tracesSampleRate).toBeLessThanOrEqual(0.05);
    expect(o.beforeSendTransaction).toBe(scrubTransaction);
  });
});
