import { act, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { beforeEach, describe, expect, it, vi } from "vitest";
import { Toaster } from "@/core/ui";
import { BranchPicker } from "./BranchPicker";

const nav = vi.hoisted(() => ({
  path: "/",
  query: "",
  refresh: vi.fn(),
  replace: vi.fn(),
}));
vi.mock("next/navigation", () => ({
  useRouter: () => ({ refresh: nav.refresh, replace: nav.replace }),
  usePathname: () => nav.path,
  useSearchParams: () => new URLSearchParams(nav.query),
}));

const branches = [
  { id: "a", name: "Alpha" },
  { id: "b", name: "Beta" },
];
const open = (path: string, query: string, save = vi.fn(async () => true)) => {
  nav.path = path;
  nav.query = query;
  render(
    <>
      <BranchPicker branches={branches} active={null} save={save} />
      <Toaster />
    </>,
  );
  return save;
};
const pick = (value: string) =>
  fireEvent.change(screen.getByRole("combobox"), { target: { value } });

describe("the top-bar location picker (DL-3460)", () => {
  beforeEach(() => {
    nav.refresh.mockReset();
    nav.replace.mockReset();
  });

  it("is not shown to people with one location", () => {
    render(<BranchPicker branches={branches.slice(0, 1)} active={null} save={vi.fn()} />);
    expect(screen.queryByRole("combobox")).toBeNull();
  });

  it("remembers the pick and reads the page again", async () => {
    const save = open("/customers", "");
    pick("b");
    await waitFor(() => expect(nav.refresh).toHaveBeenCalled());
    expect(save).toHaveBeenCalledWith("b");
    expect(nav.replace).not.toHaveBeenCalled();
  });

  it.each([
    ["/", "b=a", "/"],
    ["/dashboard", "b=all&d=2026-12-01", "/dashboard?d=2026-12-01"],
    ["/jobs/batches", "branch=a", "/jobs/batches"],
  ])("a page that follows the pick (%s) drops its own location", async (path, query, next) => {
    open(path, query);
    pick("b");
    await waitFor(() => expect(nav.replace).toHaveBeenCalledWith(next));
  });

  it("a page with its own location filter keeps it", async () => {
    open("/activity", "branch=a");
    pick("b");
    await waitFor(() => expect(nav.refresh).toHaveBeenCalled());
    expect(nav.replace).not.toHaveBeenCalled();
  });

  it("keeps keyboard focus while the page follows, and shows the page's own answer", async () => {
    nav.path = "/customers";
    nav.query = "";
    const at = (active: string | null) => (
      <BranchPicker branches={branches} active={active} save={async () => true} />
    );
    const { rerender } = render(at(null));
    const box = screen.getByRole("combobox") as HTMLSelectElement;
    box.focus();
    pick("b");
    await waitFor(() => expect(nav.refresh).toHaveBeenCalled());
    rerender(at("b"));
    expect(screen.getByRole("combobox")).toBe(box);
    expect(document.activeElement).toBe(box);
    expect(box.disabled).toBe(false);
    expect(box.value).toBe("b");
    rerender(at(null)); // the location was closed since
    expect(box.value).toBe("");
  });

  it("does not pull back a person who moved on while the pick was being saved", async () => {
    nav.path = "/dashboard";
    nav.query = "b=all";
    let done: (ok: boolean) => void = () => {};
    const save = () => new Promise<boolean>((r) => (done = r));
    const { rerender } = render(<BranchPicker branches={branches} active={null} save={save} />);
    pick("b");
    nav.path = "/customers";
    nav.query = "";
    rerender(<BranchPicker branches={branches} active={null} save={save} />);
    done(true);
    await waitFor(() => expect(nav.refresh).toHaveBeenCalled());
    expect(nav.replace).not.toHaveBeenCalled();
  });

  it("two quick picks: the first answer does not move the box, a failed second goes back to the first", async () => {
    nav.path = "/customers";
    nav.query = "";
    const answers: Array<(ok: boolean) => void> = [];
    const save = () => new Promise<boolean>((r) => answers.push(r));
    const at = (active: string | null) => (
      <BranchPicker branches={branches} active={active} save={save} />
    );
    const { rerender } = render(at(null));
    const box = screen.getByRole("combobox") as HTMLSelectElement;
    pick("a");
    pick("b");
    rerender(at("a")); // the page follows the first pick while the second is still being saved
    await act(async () => answers[0]!(true));
    expect(box.value).toBe("b");
    await act(async () => answers[1]!(false));
    expect(box.value).toBe("a");
  });

  it("keeps a filter that was changed on the page while the pick was being saved", async () => {
    nav.path = "/dashboard";
    nav.query = "b=a";
    let done: (ok: boolean) => void = () => {};
    const save = () => new Promise<boolean>((r) => (done = r));
    const { rerender } = render(<BranchPicker branches={branches} active="a" save={save} />);
    pick("b");
    nav.query = "b=a&d=2026-12-01";
    rerender(<BranchPicker branches={branches} active="a" save={save} />);
    done(true);
    await waitFor(() => expect(nav.replace).toHaveBeenCalledWith("/dashboard?d=2026-12-01"));
  });

  it("goes back and says so when the pick could not be saved", async () => {
    open(
      "/",
      "",
      vi.fn(async () => false),
    );
    pick("b");
    expect(await screen.findByText("The choice was not saved. Try again.")).toBeTruthy();
    expect((screen.getByRole("combobox") as HTMLSelectElement).value).toBe("");
    expect(nav.refresh).not.toHaveBeenCalled();
  });
});
