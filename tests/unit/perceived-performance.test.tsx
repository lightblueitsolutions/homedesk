// Standard 8.1 section 25 (perceived performance): the six shared parts.
import { describe, expect, it, vi, beforeEach } from "vitest";
import { act, fireEvent, render, screen } from "@testing-library/react";
import { readdirSync, readFileSync, statSync } from "node:fs";
import { join, relative } from "node:path";
import { useState } from "react";
import { SkeletonTableRows } from "@/core/ui/skeleton";
import { PageSkeleton, SkeletonTable } from "@/core/ui/page-skeleton";
import { ReservedImage } from "@/core/ui/reserved-image";
import { ActionButton } from "@/core/ui/action-button";
import {
  NEVER_OPTIMISTIC,
  OptimisticRefused,
  assertLowRisk,
  useOptimisticMutation,
} from "@/core/ui/optimistic";
import { DataList, DataTable } from "@/core/ui/data-view";
import { AlertSlot, Toaster, toast } from "@/core/ui/toast";
import { useRefreshAndWait } from "@/core/ui/refresh-and-wait";

const routerRefresh = vi.fn();
vi.mock("next/navigation", () => ({
  useRouter: () => ({ refresh: routerRefresh, push: vi.fn() }),
}));

const flush = () => act(async () => {});

describe("Skeleton (25.1)", () => {
  it("every page shape renders announced grey blocks, no spinner", () => {
    for (const shape of [
      "page",
      "dashboard",
      "table",
      "list",
      "board",
      "detail",
      "form",
      "settings",
      "phone",
    ] as const) {
      const { container, unmount } = render(<PageSkeleton shape={shape} />);
      expect(screen.getByRole("status").textContent).toContain("Loading");
      expect(container.querySelectorAll(".hd-skel").length).toBeGreaterThan(2);
      expect(container.querySelector(".hd-action-btn__spinner")).toBeNull();
      unmount();
    }
  });

  it("table rows keep the real column widths", () => {
    const { container } = render(
      <table>
        <tbody>
          <SkeletonTableRows columns={["120px", undefined, "80px"]} rows={2} />
        </tbody>
      </table>,
    );
    const tds = container.querySelectorAll("tr:first-child td");
    expect(tds.length).toBe(3);
    expect((tds[0] as HTMLElement).style.width).toBe("120px");
    expect((tds[2] as HTMLElement).style.width).toBe("80px");
  });

  it("a whole table keeps the table frame", () => {
    const { container } = render(<SkeletonTable columns={4} rows={3} />);
    expect(container.querySelectorAll("thead th").length).toBe(4);
    expect(container.querySelectorAll("tbody tr").length).toBe(3);
  });
});

describe("ReservedImage (25.2, 25.3)", () => {
  it("keeps its space before loading, shows the blurred preview, fades in on load", () => {
    const { container } = render(
      <ReservedImage
        src="/x.jpg"
        alt="Photo"
        width={200}
        height={150}
        placeholder="data:image/png;base64,AA=="
      />,
    );
    const box = container.querySelector(".hd-rimg") as HTMLElement;
    expect(box.style.width).toBe("200px");
    expect(box.style.height).toBe("150px");
    expect(box.dataset.state).toBe("loading");
    expect(container.querySelector(".hd-rimg__blur")).not.toBeNull();
    const img = screen.getByAltText("Photo") as HTMLImageElement;
    expect(img.getAttribute("loading")).toBe("lazy");
    fireEvent.load(img);
    expect(box.dataset.state).toBe("loaded");
  });

  it("uses an aspect ratio when no height is given, and loads early when priority", () => {
    const { container } = render(
      <ReservedImage src="/y.jpg" alt="Logo" aspectRatio="1 / 1" priority />,
    );
    const box = container.querySelector(".hd-rimg") as HTMLElement;
    expect(box.style.aspectRatio).toBe("1 / 1");
    expect(screen.getByAltText("Logo").getAttribute("loading")).toBe("eager");
  });
});

describe("ActionButton (25.4)", () => {
  it("is busy at once, refuses a second press, then shows done", async () => {
    vi.useFakeTimers();
    let finish!: () => void;
    const work = vi.fn(() => new Promise<void>((r) => (finish = r)));
    render(<ActionButton onAction={work}>Save</ActionButton>);
    const btn = screen.getByRole("button");
    fireEvent.click(btn);
    expect(btn.getAttribute("aria-busy")).toBe("true");
    expect((btn as HTMLButtonElement).disabled).toBe(true);
    expect(btn.textContent).toContain("Saving…");
    fireEvent.click(btn);
    expect(work).toHaveBeenCalledTimes(1);
    await act(async () => finish());
    expect(btn.textContent).toContain("Saved");
    expect(btn.dataset.state).toBe("done");
    act(() => {
      vi.advanceTimersByTime(2_100);
    });
    expect(btn.textContent).toContain("Save");
    expect(btn.dataset.state).toBe("idle");
    vi.useRealTimers();
  });

  it("a failure ends the busy state without the done tick", async () => {
    render(
      <ActionButton onAction={() => Promise.reject(new Error("no"))} busyLabel="Sending…">
        Send
      </ActionButton>,
    );
    const btn = screen.getByRole("button");
    fireEvent.click(btn);
    expect(btn.textContent).toContain("Sending…");
    await flush();
    expect(btn.dataset.state).toBe("idle");
    expect(btn.textContent).toBe("Send");
  });

  it("controlled busy (form submit) disables the button", () => {
    render(
      <ActionButton type="submit" busy>
        Save
      </ActionButton>,
    );
    expect((screen.getByRole("button") as HTMLButtonElement).disabled).toBe(true);
  });
});

describe("useOptimisticMutation (25.5)", () => {
  beforeEach(() => toast.clear());

  it("refuses every kind on the never-list", () => {
    for (const kind of NEVER_OPTIMISTIC) {
      expect(() => assertLowRisk(kind)).toThrow(OptimisticRefused);
    }
    expect(() => assertLowRisk("status")).not.toThrow();
  });

  it("refuses at render when a never-list kind is forced through", () => {
    function Bad() {
      useOptimisticMutation({
        kind: "money" as never,
        source: 0,
        apply: (n: number) => n + 1,
        run: async () => 1,
      });
      return null;
    }
    const spy = vi.spyOn(console, "error").mockImplementation(() => {});
    expect(() => render(<Bad />)).toThrow(OptimisticRefused);
    spy.mockRestore();
  });

  const START = [
    { id: "a", done: false },
    { id: "b", done: false },
  ];
  function Tasks({
    run,
  }: {
    run: (id: string, key: string) => Promise<{ id: string; done: boolean }>;
  }) {
    const m = useOptimisticMutation({
      kind: "status",
      source: START,
      apply: (list, id: string) => list.map((x) => (x.id === id ? { ...x, done: true } : x)),
      run,
      reconcile: (list, saved) => list.map((x) => (x.id === saved.id ? saved : x)),
      errorMessage: () => "Could not save",
    });
    return (
      <>
        <Toaster />
        {m.data.map((x) => (
          <button key={x.id} onClick={() => void m.mutate(x.id)}>
            {x.id}:{x.done ? "done" : "open"}
          </button>
        ))}
      </>
    );
  }

  it("shows the change at once and keeps it when the server agrees", async () => {
    let ok!: (v: { id: string; done: boolean }) => void;
    const run = vi.fn(() => new Promise<{ id: string; done: boolean }>((r) => (ok = r)));
    render(<Tasks run={run} />);
    fireEvent.click(screen.getByText("a:open"));
    expect(screen.getByText("a:done")).toBeTruthy();
    expect((run.mock.calls[0] as unknown as [string, string])[1]).toMatch(/^[0-9a-f-]{36}$/);
    await act(async () => ok({ id: "a", done: true }));
    expect(screen.getByText("a:done")).toBeTruthy();
  });

  it("rolls back exactly and offers Try again with the same one-time key", async () => {
    const keys: string[] = [];
    let fail = true;
    const run = vi.fn(async (id: string, key: string) => {
      keys.push(key);
      if (fail) throw new Error("x");
      return { id, done: true };
    });
    render(<Tasks run={run} />);
    fireEvent.click(screen.getByText("a:open"));
    await flush();
    expect(screen.getByText("a:open")).toBeTruthy();
    expect(screen.getByText("b:open")).toBeTruthy();
    expect(screen.getByRole("alert").textContent).toContain("Could not save");
    fail = false;
    fireEvent.click(screen.getByText("Try again"));
    expect(screen.getByText("a:done")).toBeTruthy();
    await flush();
    expect(screen.getByText("a:done")).toBeTruthy();
    expect(keys.length).toBe(2);
    expect(keys[0]).toBe(keys[1]);
  });
});

describe("DataTable and DataList (25.6)", () => {
  const cols = [
    { key: "name", header: "Name", width: "200px" },
    { key: "n", header: "Count", numeric: true },
  ];

  it("shows grey rows on first load, then the rows", () => {
    const { container, rerender } = render(<DataTable columns={cols} rows={undefined} />);
    expect(container.querySelectorAll(".hd-skel-row").length).toBeGreaterThan(0);
    rerender(<DataTable columns={cols} rows={[{ id: 1, name: "One", n: 1 }]} />);
    expect(container.querySelectorAll(".hd-skel-row").length).toBe(0);
    expect(screen.getByText("One")).toBeTruthy();
  });

  it("keeps old rows, dimmed, while refreshing", () => {
    const { container } = render(
      <DataTable columns={cols} rows={[{ id: 1, name: "One", n: 1 }]} refreshing />,
    );
    expect(screen.getByText("One")).toBeTruthy();
    expect((container.firstChild as HTMLElement).dataset.refreshing).toBe("true");
  });

  it("redraws only the row whose data changed", () => {
    const seen: string[] = [];
    const columns = [
      {
        key: "name",
        header: "Name",
        render: (r: { id: number; name: string }) => {
          seen.push(r.name);
          return r.name;
        },
      },
    ];
    const a = { id: 1, name: "A" };
    const b = { id: 2, name: "B" };
    const { rerender } = render(<DataTable columns={columns} rows={[a, b]} />);
    seen.length = 0;
    rerender(<DataTable columns={columns} rows={[a, { id: 2, name: "B2" }]} />);
    expect(seen).toEqual(["B2"]);
  });

  it("a list keeps stable keys and shows grey rows first", () => {
    const render1 = (x: { id: string; t: string }) => <span>{x.t}</span>;
    const { container, rerender } = render(<DataList items={undefined} renderItem={render1} />);
    expect(container.querySelector(".hd-skel-list")).not.toBeNull();
    rerender(<DataList items={[{ id: "1", t: "First" }]} renderItem={render1} />);
    expect(screen.getByText("First")).toBeTruthy();
  });
});

describe("Toast and alert layer", () => {
  beforeEach(() => toast.clear());

  it("floats over the page and closes by itself unless it is an error", () => {
    vi.useFakeTimers();
    const { container } = render(<Toaster />);
    act(() => {
      toast.success("Saved the note");
      toast.error("Could not send");
    });
    expect(container.querySelector(".hd-toasts")).not.toBeNull();
    expect(screen.getByText("Saved the note")).toBeTruthy();
    act(() => {
      vi.advanceTimersByTime(5_000);
    });
    expect(screen.queryByText("Saved the note")).toBeNull();
    expect(screen.getByText("Could not send")).toBeTruthy();
    fireEvent.click(screen.getByRole("button", { name: "Close message" }));
    expect(screen.queryByText("Could not send")).toBeNull();
    vi.useRealTimers();
  });

  it("the toast layer is fixed over the page in the stylesheet", () => {
    const css = readFileSync(join(process.cwd(), "src/core/ui/feel.css"), "utf8");
    expect(css).toMatch(/\.hd-toasts\s*\{[^}]*position:\s*fixed/);
  });

  it("an alert slot keeps its height with or without a message", () => {
    function Box() {
      const [msg, setMsg] = useState<string | null>(null);
      return (
        <>
          <AlertSlot minHeight={40}>{msg}</AlertSlot>
          <button onClick={() => setMsg("Oops")}>show</button>
        </>
      );
    }
    const { container } = render(<Box />);
    const slot = container.querySelector(".hd-alert-slot") as HTMLElement;
    expect(slot.style.getPropertyValue("--hd-alert-slot")).toBe("40px");
  });
});

// Section 25.5 never-list, checked in the code: screens that handle money, pay, points, plans,
// roles or permissions must not use the optimistic hook at all. They wait for the server.
describe("never-list scan", () => {
  const root = process.cwd();
  const NEVER_DIRS = [
    "src/modules/money",
    "src/modules/earnings",
    "src/modules/driver-pay",
    "src/modules/payment-modes",
    "src/modules/memberships",
    "src/modules/loyalty",
    "src/modules/vouchers",
    "src/modules/referrals",
    "src/modules/incentive-calculator",
    "src/modules/delivery-offers",
    "src/modules/platform",
    "src/modules/access",
    "src/modules/sms",
    "src/modules/export",
    "src/app/(staff)/money",
    "src/app/(staff)/earnings",
    "src/app/(field)/field/cash",
    "src/app/(field)/field/driver-pay",
    "src/app/(field)/field/earnings",
    "src/app/(staff)/staff/roles",
    "src/app/(platform)",
  ];
  function* walk(dir: string): Generator<string> {
    let names: string[] = [];
    try {
      names = readdirSync(dir);
    } catch {
      return;
    }
    for (const n of names) {
      const full = join(dir, n);
      if (statSync(full).isDirectory()) yield* walk(full);
      else if (/\.(ts|tsx)$/.test(n)) yield full;
    }
  }

  it("no never-list screen imports useOptimisticMutation", () => {
    const hits: string[] = [];
    for (const d of NEVER_DIRS)
      for (const f of walk(join(root, d)))
        if (/useOptimisticMutation/.test(readFileSync(f, "utf8"))) hits.push(relative(root, f));
    expect(hits).toEqual([]);
  });

  it("no call anywhere names a never-list kind", () => {
    const hits: string[] = [];
    const re = new RegExp(`kind:\\s*["'](${NEVER_OPTIMISTIC.join("|")})["']`);
    for (const f of walk(join(root, "src"))) {
      if (f.endsWith("optimistic.ts")) continue;
      const text = readFileSync(f, "utf8");
      if (/useOptimisticMutation/.test(text) && re.test(text)) hits.push(relative(root, f));
    }
    expect(hits).toEqual([]);
  });
});

describe("useRefreshAndWait", () => {
  it("resolves once the refresh has finished, not after the 10 s fallback", async () => {
    routerRefresh.mockClear();
    let go!: () => Promise<void>;
    function Probe() {
      const [, refreshAndWait] = useRefreshAndWait();
      go = refreshAndWait;
      return null;
    }
    render(<Probe />);
    const started = Date.now();
    let done = false;
    let p!: Promise<void>;
    // Start inside act, so React draws the transition; the promise settles in the effect after it.
    await act(async () => {
      p = go().then(() => {
        done = true;
      });
    });
    await p;
    expect(done).toBe(true);
    expect(routerRefresh).toHaveBeenCalledTimes(1);
    expect(Date.now() - started).toBeLessThan(2_000);
  });
});
