import { StrictMode } from "react";
import { act, cleanup, render, screen, waitFor, fireEvent } from "@testing-library/react";
import { renderToReadableStream } from "react-dom/server.browser";
import { afterEach, describe, expect, it, vi } from "vitest";
import { CustomersProvider, sampleViewer } from "./components/CustomersProvider";
import { CustomerDirectory } from "./components/CustomerDirectory";
import { createMemoryCustomersRepository, sampleCustomersStore } from "./data/memory";
import { readDirectory } from "./server/directory";
import type { CustomersServer } from "./data/supabase";
import type { Who } from "./server/handler";
import type { DirectoryStart } from "./types";
import { PhoneMaskProvider } from "@/core/phone/PhoneMaskProvider";
import { setBrowserPhoneMask } from "@/core/phone/mask";

vi.mock("next/navigation", () => ({
  useRouter: () => ({ push: vi.fn() }),
  usePathname: () => "/customers",
}));

afterEach(() => {
  cleanup();
  setBrowserPhoneMask(false);
});

const owner: Who = { tenantId: "t", isOwner: true, permissions: {} };

/** A repository that counts what is asked of it. */
function counted(points = false) {
  const store = sampleCustomersStore();
  if (points) store.extras = { pointsOn: true, membersOn: false, rows: {} };
  const repo = createMemoryCustomersRepository(store);
  const asked: string[] = [];
  for (const name of ["find", "listExtras", "branches", "flagTypes"] as const) {
    const real = repo[name].bind(repo) as (...args: unknown[]) => unknown;
    (repo as unknown as Record<string, unknown>)[name] = (...args: unknown[]) => {
      asked.push(name);
      return real(...args);
    };
  }
  return { repo, asked };
}

const directory = (
  repo: ReturnType<typeof counted>["repo"],
  first?: Promise<DirectoryStart | null>,
) => (
  <CustomersProvider repository={repo} viewer={sampleViewer}>
    <CustomerDirectory first={first} />
  </CustomersProvider>
);
const people = () => screen.queryAllByText("Sample Customer One").length;

describe("the directory's first page is read by the server (DL-5744)", () => {
  it("gives what the browser would have asked for", async () => {
    const { repo, asked } = counted();
    const start = await readDirectory(owner, repo as unknown as CustomersServer);
    expect(asked.sort()).toEqual(["branches", "find", "flagTypes", "listExtras"]);
    expect(start?.rows).toEqual(
      await repo.find({ query: "", lastJob: "any", sort: "recent", limit: 50, offset: 0 }),
    );
    expect(start?.extras).toEqual(await repo.listExtras(start!.rows.map((r) => r.id)));
    expect(start?.branches).toEqual(await repo.branches());
    expect(start?.flagTypes).toEqual(await repo.flagTypes());
  });

  it("gives nothing to a person who may not see customers", async () => {
    const { repo, asked } = counted();
    const nobody: Who = { tenantId: "t", isOwner: false, permissions: { "jobs.view": "full" } };
    expect(await readDirectory(nobody, repo as unknown as CustomersServer)).toBeNull();
    expect(asked).not.toContain("find");
    expect(asked).not.toContain("listExtras");
  });

  it("offers only the person's own locations in its filter", async () => {
    const { repo } = counted();
    const [one] = await repo.branches();
    const start = await readDirectory(
      { ...owner, branchIds: [one!.id] },
      repo as unknown as CustomersServer,
    );
    expect(start?.branches).toEqual([one]);
  });

  it("the page holds the people before any of its code has run", async () => {
    const { repo, asked } = counted(true);
    const start = readDirectory(owner, repo as unknown as CustomersServer);
    await start;
    asked.length = 0;
    const draw = async (masked: boolean) => {
      const stream = await renderToReadableStream(
        <PhoneMaskProvider masked={masked}>{directory(repo, start)}</PhoneMaskProvider>,
      );
      await stream.allReady;
      return new Response(stream).text();
    };
    const html = await draw(false);
    expect(html).toContain("Sample Customer One");
    expect(html).toContain("3 customers");
    expect(html).toContain("+91 98111 00001");
    expect(html).toContain("Points about to end");
    // A company that hides phone numbers hides them here too.
    const masked = await draw(true);
    expect(masked).toContain("•••• 0001");
    expect(masked).not.toContain("98111 00001");
    expect(asked).toEqual([]);
  });

  it("is not asked for again, and a search still is", async () => {
    const { repo, asked } = counted();
    const start = readDirectory(owner, repo as unknown as CustomersServer);
    await start;
    asked.length = 0;
    await act(async () => {
      render(directory(repo, start));
    });
    expect(people()).toBeGreaterThan(0);
    await act(() => new Promise((r) => setTimeout(r, 300)));
    expect(asked).toEqual([]);
    fireEvent.change(screen.getAllByLabelText("Search")[0]!, { target: { value: "98111 00002" } });
    // A row stands before its extras are asked for, so each step waits for both questions.
    await waitFor(() => expect(asked).toEqual(["find", "listExtras"]), { timeout: 5000 });
    await waitFor(() => expect(people()).toBe(0), { timeout: 5000 });
    expect(screen.getAllByText("Sample Customer Two").length).toBeGreaterThan(0);
    // Back to everybody: the list is asked for, not taken from the first page of a while ago.
    fireEvent.change(screen.getAllByLabelText("Search")[0]!, { target: { value: "" } });
    await waitFor(() => expect(asked).toEqual(["find", "listExtras", "find", "listExtras"]), {
      timeout: 5000,
    });
    await waitFor(() => expect(people()).toBeGreaterThan(0), { timeout: 5000 });
  });

  it("is asked for again when the screen comes back from the browser's memory", async () => {
    const { repo, asked } = counted();
    const start = readDirectory(owner, repo as unknown as CustomersServer);
    await start;
    const before = await act(async () => render(directory(repo, start)));
    before.unmount();
    asked.length = 0;
    await act(async () => {
      render(directory(repo, start));
    });
    expect(people()).toBeGreaterThan(0);
    await waitFor(() =>
      expect(asked.sort()).toEqual(["branches", "find", "flagTypes", "listExtras"]),
    );
  });

  it("a refresh of the page brings its new first page", async () => {
    const { repo } = counted();
    const start = readDirectory(owner, repo as unknown as CustomersServer);
    await start;
    const view = await act(async () => render(directory(repo, start)));
    const read = (await start)!;
    const renamed = Promise.resolve({
      ...read,
      rows: read.rows.map((r) => ({ ...r, name: `${r.name} new` })),
    });
    await act(async () => view.rerender(directory(repo, renamed)));
    await waitFor(() =>
      expect(screen.getAllByText("Sample Customer One new").length).toBeGreaterThan(0),
    );
  });

  it("the browser asks when the server could not read it", async () => {
    const { repo, asked } = counted();
    render(<StrictMode>{directory(repo, Promise.resolve(null))}</StrictMode>);
    await waitFor(() => expect(people()).toBeGreaterThan(0));
    expect(asked).toContain("find");
  });
});
