import { describe, expect, it } from "vitest";
import { activityArgs, activityText, csvCell, filtersFrom, refusalText, statusLine } from "./view";

describe("AI Assistant wording (standard 6.1 §22)", () => {
  it("says every refusal in plain words, and an unknown one as not active", () => {
    expect(refusalText("plan")).toBe(
      "Your company's plan does not include AI assistant. Ask your Super Admin.",
    );
    expect(refusalText("role_off")).toBe(
      "Your role doesn't include AI assistant. Ask your Super Admin to switch on AI assistant (MCP) for your role in Role Master.",
    );
    // The company switch is gone (DL-3920): its old refusal reads as not active.
    expect(refusalText("tenant_off")).toBe("This account is not active. Ask your administrator.");
    expect(refusalText("something_else")).toBe(
      "This account is not active. Ask your administrator.",
    );
    expect(refusalText(null)).toBeNull();
  });

  it("shows the status line of the AI Assistant page", () => {
    expect(statusLine([])).toBe("No AI connected");
    expect(statusLine([{ ai_app: "Claude" }, { ai_app: "ChatGPT" }, { ai_app: "Claude" }])).toBe(
      "Connected: Claude, ChatGPT",
    );
  });

  it("words each kind of AI Activity row", () => {
    const row = { kind: "", reason: null, action: null, tool: null };
    expect(activityText({ ...row, kind: "ai_assistant.connection.connected" })).toBe("Connected");
    expect(
      activityText({ ...row, kind: "ai_assistant.connection.disconnected", reason: "tenant_off" }),
    ).toBe("Disconnected: AI assistant access switched off for the company");
    expect(
      activityText({ ...row, kind: "ai_assistant.connection.disconnected", reason: "role_off" }),
    ).toBe("Disconnected: role no longer allows AI assistant access");
    expect(activityText({ ...row, kind: "ai_assistant.connection.refused", reason: "plan" })).toBe(
      "Refused: Your company's plan does not include AI assistant. Ask your Super Admin.",
    );
    expect(
      activityText({ ...row, kind: "ai_assistant.tool.called", action: "Viewed order HD-12" }),
    ).toBe("Viewed order HD-12");
  });

  it("keeps only well-formed filters and never sends a person filter for one's own list", () => {
    const f = filtersFrom({
      from: "2026-12-01",
      to: "not a date",
      kind: "deleted",
      user: "11111111-1111-4111-8111-111111111111",
      ai_app: "Claude",
    });
    expect(f).toEqual({
      ai_app: "Claude",
      from: "2026-12-01",
      to: undefined,
      kind: undefined,
      user: "11111111-1111-4111-8111-111111111111",
      role: undefined,
    });
    expect(activityArgs(false, f).p_staff).toBeNull();
    expect(activityArgs(true, f).p_staff).toBe("11111111-1111-4111-8111-111111111111");
  });

  it("keeps spreadsheet formulas out of the export", () => {
    expect(csvCell("=HYPERLINK(1)")).toBe("'=HYPERLINK(1)");
    expect(csvCell('a "b", c')).toBe('"a ""b"", c"');
  });
});
