import { beforeEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor, within } from "@testing-library/react";

const push = vi.fn();
const refresh = vi.fn();
let path = "/settings/company";
vi.mock("next/navigation", () => ({
  useRouter: () => ({ push, refresh, replace: vi.fn() }),
  usePathname: () => path,
}));
const startFresh = vi.fn();
vi.mock("./start-fresh", () => ({ startFresh: () => startFresh() }));
const { SetupWizard } = await import("./SetupWizard");
const { SetupBar } = await import("./SetupBar");
const { SetupSwitch } = await import("./SetupSwitch");

const state = (done: string[], skipped: string[] = []) => ({ done, skipped, finished: false });
const mark = vi.fn(async (): Promise<{ ok: boolean; error?: string }> => ({ ok: true }));
const facts = [
  { step: "company" as const, text: "Demo Healthcare. Customers are called Patient." },
  { step: "staff" as const, text: "4 people" },
];

beforeEach(() => {
  cleanup();
  push.mockClear();
  refresh.mockClear();
  mark.mockReset().mockResolvedValue({ ok: true });
});

describe("the list of set-up steps (DL-6423)", () => {
  it("gives one step at a time, in order, and no way to tick it from the list", () => {
    render(<SetupWizard state={state(["company"])} facts={[]} mark={mark} />);
    const steps = screen.getAllByRole("listitem");
    expect(
      within(steps[1]!)
        .getByRole("link", { name: /Open: First/ })
        .getAttribute("href"),
    ).toBe("/branches/new");
    expect(steps[1]!.getAttribute("aria-current")).toBe("step");
    expect(within(steps[0]!).getByRole("link", { name: /Change: Company/ })).toBeTruthy();
    expect(within(steps[2]!).queryByRole("link")).toBeNull();
    expect(screen.queryByRole("button", { name: /done/i })).toBeNull();
    expect(
      screen.getByRole("button", { name: "Start using HomeDesk" }).hasAttribute("disabled"),
    ).toBe(true);
  });

  it("skips a step that is not needed", async () => {
    render(
      <SetupWizard state={state(["company", "branch", "workspaces"])} facts={[]} mark={mark} />,
    );
    fireEvent.click(screen.getByRole("button", { name: "Skip" }));
    await waitFor(() =>
      expect(mark).toHaveBeenCalledWith("payment_modes", "skip", expect.any(String)),
    );
    await waitFor(() => expect(refresh).toHaveBeenCalled());
  });

  it("ends with what was really set, and names what was left as it was", () => {
    render(
      <SetupWizard
        state={state(
          ["company", "branch", "workspaces", "staff"],
          ["payment_modes", "transport", "templates", "incentive"],
        )}
        facts={facts}
        mark={mark}
      />,
    );
    const summary = screen.getByRole("region", { name: "Summary" });
    expect(within(summary).getByText(/Customers are called Patient/)).toBeTruthy();
    expect(within(summary).getByText("4 people")).toBeTruthy();
    expect(within(summary).getAllByText(/Skipped/).length).toBe(4);
    expect(
      screen.getByRole("button", { name: "Start using HomeDesk" }).hasAttribute("disabled"),
    ).toBe(false);
  });
});

describe("starting to use HomeDesk", () => {
  it("loads the home page afresh, so the set-up does not take the person back", async () => {
    render(
      <SetupWizard state={state(["company", "branch", "workspaces"])} facts={[]} mark={mark} />,
    );
    fireEvent.click(screen.getByRole("button", { name: "Start using HomeDesk" }));
    await waitFor(() => expect(startFresh).toHaveBeenCalledOnce());
    expect(mark).toHaveBeenCalledWith(null, "finish", expect.any(String));
  });
});

describe("the bar on the screen of a step", () => {
  it("writes down that the screen was opened, then one press marks it and goes back", async () => {
    path = "/settings/company";
    render(<SetupBar state={state([])} mark={mark} />);
    expect(screen.getByText(/Step 1 of 8/)).toBeTruthy();
    await waitFor(() => expect(mark).toHaveBeenCalledWith("company", "open", expect.any(String)));
    expect(screen.queryByRole("button", { name: "Skip" })).toBeNull();
    fireEvent.click(screen.getByRole("button", { name: "This step is done" }));
    await waitFor(() => expect(mark).toHaveBeenCalledWith("company", "done", expect.any(String)));
    await waitFor(() => expect(push).toHaveBeenCalledWith("/setup"));
  });

  it("stays and says what is missing when the step is not done yet", async () => {
    path = "/settings/workspaces/new";
    mark.mockImplementation(async () => ({ ok: false, error: "workspace_needed" }));
    render(<SetupBar state={state(["company", "branch"])} mark={mark} />);
    fireEvent.click(await screen.findByRole("button", { name: "This step is done" }));
    await screen.findByText("Add an active workspace first.");
    expect(push).not.toHaveBeenCalled();
  });

  it("only shows the way back on a step that is done, a reminder on other screens, and nothing on the list itself", () => {
    path = "/branches/abc";
    render(<SetupBar state={state(["company", "branch"])} mark={mark} />);
    expect(screen.getByRole("link", { name: "Back to the set-up steps" })).toBeTruthy();
    expect(screen.queryByRole("button", { name: "This step is done" })).toBeNull();
    cleanup();
    path = "/settings/audit";
    render(<SetupBar state={state([])} mark={mark} />);
    expect(screen.getByText("Your set-up is not finished yet.")).toBeTruthy();
    expect(screen.getByRole("link", { name: "Back to the set-up steps" })).toBeTruthy();
    cleanup();
    path = "/setup";
    const { container } = render(<SetupBar state={state([])} mark={mark} />);
    expect(container.textContent).toBe("");
  });
});

describe("the set-up steps shown again after the start (DL-5867)", () => {
  const again = { done: ["company"], skipped: [], finished: true };
  it("can be put away whatever is left, and says so", async () => {
    render(<SetupWizard state={again} facts={[]} mark={mark} />);
    expect(screen.queryByRole("button", { name: "Start using HomeDesk" })).toBeNull();
    fireEvent.click(screen.getByRole("button", { name: "Put the steps away" }));
    await waitFor(() => expect(mark).toHaveBeenCalledWith(null, "finish", expect.any(String)));
    await waitFor(() => expect(startFresh).toHaveBeenCalled());
  });
  it("shows the bar on the screens of the steps only", () => {
    path = "/branches/new";
    const { rerender } = render(<SetupBar state={again} mark={mark} />);
    expect(screen.getByRole("button", { name: "This step is done" })).toBeTruthy();
    path = "/today";
    rerender(<SetupBar state={again} mark={mark} />);
    expect(screen.queryByRole("region", { name: "Set up HomeDesk" })).toBeNull();
  });
});

describe("the switch on the company profile (DL-5867)", () => {
  const toggle = () => screen.getByRole("switch", { name: "Show the set-up steps" });
  it("is on while the set-up is not finished, and says what is still needed when it is switched off", async () => {
    mark.mockResolvedValue({ ok: false, error: "steps_needed" });
    render(<SetupSwitch shown mark={mark} />);
    expect(screen.getByRole("link", { name: "Open the set-up steps" }).getAttribute("href")).toBe(
      "/setup",
    );
    fireEvent.click(toggle());
    expect((await screen.findByRole("alert")).textContent).toBe("Finish steps 1 to 3 first.");
    expect(toggle().getAttribute("aria-checked")).toBe("true");
    expect(mark).toHaveBeenCalledWith(null, "finish", expect.any(String));
  });
  it("shows the steps again", async () => {
    render(<SetupSwitch shown={false} mark={mark} />);
    expect(screen.queryByRole("link")).toBeNull();
    fireEvent.click(toggle());
    await waitFor(() => expect(mark).toHaveBeenCalledWith(null, "show", expect.any(String)));
    expect(await screen.findByRole("link", { name: "Open the set-up steps" })).toBeTruthy();
    expect(refresh).toHaveBeenCalled();
  });
});
