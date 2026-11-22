import { describe, expect, it } from "vitest";
import { formatClockTime, formatShortDate } from "@/core/dates";
import { isNewVersion } from "@/core/shell/version";
import { t } from "@/core/i18n";
import { moduleRegistries } from "@/modules/registry.generated";

describe("clock formatting", () => {
  const d = new Date("2026-11-22T10:42:09Z"); // 4:12:09 PM in India
  it("is 12-hour with seconds in the tenant time zone", () => {
    expect(formatClockTime(d, "Asia/Kolkata")).toBe("04:12:09 PM");
    expect(formatClockTime(new Date("2026-11-22T22:30:00Z"), "Asia/Kolkata")).toBe("04:00:00 AM");
  });
  it("writes dates as 22 Nov 2026", () => {
    expect(formatShortDate(d, "Asia/Kolkata")).toBe("22 Nov 2026");
  });
});

describe("update detection", () => {
  it("flags a different deployment only", () => {
    expect(isNewVersion("abc", "abc")).toBe(false);
    expect(isNewVersion("abc", "def")).toBe(true);
    expect(isNewVersion("abc", undefined)).toBe(false);
    expect(isNewVersion("abc", "")).toBe(false);
  });
});

describe("language files", () => {
  it("looks up keys and fills values", () => {
    expect(t("shell.nav.home")).toBe("Home");
    expect(t("core.toggle.turnAllOn")).toBe("Turn all on");
  });
});

describe("menu registry", () => {
  it("every menu label exists in the language files", () => {
    for (const reg of moduleRegistries)
      for (const g of reg.nav) {
        expect(t(g.labelKey)).not.toBe(g.labelKey);
        for (const i of g.items) expect(t(i.labelKey)).not.toBe(i.labelKey);
      }
  });
  it("never uses an industry word", () => {
    const text = JSON.stringify(moduleRegistries).toLowerCase();
    for (const w of ["pharmacy", "patient", "rickshaw"]) expect(text).not.toContain(w);
  });
});
