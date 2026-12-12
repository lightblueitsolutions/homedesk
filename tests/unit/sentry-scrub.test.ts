import { describe, expect, it } from "vitest";
import type { ErrorEvent } from "@sentry/nextjs";
import { scrubEvent, scrubText, sentryOptions } from "@/core/monitoring/sentry-options";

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
      exception: { values: [{ type: "Error", value: "No customer with mobile +919876543210" }] },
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
    expect(o.sendDefaultPii).toBe(false);
    expect(o.replaysSessionSampleRate).toBe(0);
    expect(o.replaysOnErrorSampleRate).toBe(0);
    expect(o.beforeBreadcrumb({ category: "console", message: "x" })).toBeNull();
  });
});
