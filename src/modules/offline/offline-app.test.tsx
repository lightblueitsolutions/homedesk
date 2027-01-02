import { act, cleanup, fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import { afterEach, beforeEach, expect, it, vi } from "vitest";
import type { QueueItem } from "./model";

vi.mock("next/navigation", () => ({ useRouter: () => ({ refresh: vi.fn() }) }));

let queue: QueueItem[] = [];
let hasPack = true;
const pack = {
  enabled: true,
  staff_id: "s1",
  tenant_id: "t1",
  time_zone: "Asia/Kolkata",
  savedAt: new Date().toISOString(),
  modes: [],
  jobs: [
    {
      job: {
        id: "j1",
        job_number: "PD-1",
        needs_text: "One box",
        requested_on: "2026-12-26",
        requested_window: null,
        workspace: { name: "Delivery", type: "product_delivery", proof_of_delivery: "photo" },
        branch: null,
        stage: { name: "On the way", tag: "in_progress", colour: "blue" },
        stage_changed_at: "2026-12-26T10:00:00Z",
        customer: { name: "Asha", mobile: null },
        address: null,
        is_open: true,
        proof_note: null,
        completion_blockers: ["proof_needed"],
        can: { start: false, complete: true, add_proof: true, add_note: true },
      },
      money: null,
    },
  ],
};
vi.mock("./store", () => ({
  loadPack: async () => (hasPack ? pack : null),
  wipe: vi.fn(),
  listResults: async () => [],
  listQueue: async () => [...queue],
  clearResults: vi.fn(),
  enqueue: async (q: QueueItem) => void queue.push({ ...q, seq: queue.length + 1 }),
}));
const flush = vi.fn<() => Promise<unknown>>(async () => undefined);
vi.mock("./sync", () => ({
  flush: () => flush(),
  queueOf: async () => [...queue],
  refreshPack: async () => pack,
  warmShell: vi.fn(),
  dropShell: vi.fn(),
}));

import { OfflineApp } from "./components/OfflineApp";
import { OfflineBar } from "./components/OfflineBar";
import { OfflineWipe } from "./components/OfflineWipe";

beforeEach(() => {
  queue = [];
  hasPack = true;
  flush.mockReset().mockResolvedValue(undefined);
});
afterEach(cleanup);

const openFinish = async () => {
  render(<OfflineApp />);
  fireEvent.click(await screen.findByRole("button", { name: /PD-1/ }));
  fireEvent.click(screen.getByRole("button", { name: "Complete" }));
  return screen.getByRole("dialog");
};
const takePhoto = (size: number) => {
  const file = new File(["x"], "door.jpg", { type: "image/jpeg" });
  Object.defineProperty(file, "size", { value: size });
  return act(async () => {
    fireEvent.change(document.querySelector('input[type="file"]')!, { target: { files: [file] } });
  });
};

it("says inside the open window why a photo was not taken (DL-6217)", async () => {
  const dialog = await openFinish();
  await takePhoto(6 * 1024 * 1024);
  expect(within(dialog).getByRole("alert").textContent).toMatch(/5 MB/);
  expect(screen.getAllByRole("alert")).toHaveLength(1);
});

it("sends a finish step made while its photo was being sent, right after it", async () => {
  const dialog = await openFinish();
  await waitFor(() => expect(flush).toHaveBeenCalled());
  await act(async () => undefined);
  flush.mockClear();
  let arrived = () => {};
  flush.mockImplementationOnce(() => new Promise<void>((done) => (arrived = done)));
  await takePhoto(1000);
  expect(flush).toHaveBeenCalledTimes(1);
  await act(async () => {
    fireEvent.click(within(dialog).getByRole("button", { name: "Yes, complete" }));
  });
  expect(queue.map((q) => q.kind)).toEqual(["photo", "complete"]);
  expect(flush).toHaveBeenCalledTimes(1);
  await act(async () => arrived());
  expect(flush).toHaveBeenCalledTimes(2);
});

it("says that a read-only company's changes stay on the phone, in the bar and in the list (DL-5264)", async () => {
  queue = [
    {
      seq: 1,
      id: "c1",
      ownerStaffId: "s1",
      tenantId: "t1",
      kind: "start",
      jobId: "j1",
      jobNumber: "PD-1",
      at: "2026-12-26T10:00:00Z",
      status: "stopped",
      stopKey: "company_read_only",
    },
  ];
  flush.mockResolvedValue({ sent: 0, left: 1, stoppedBy: "company_read_only" });
  const { unmount } = render(<OfflineBar />);
  expect((await screen.findByText(/1 change waiting/)).textContent).toMatch(
    /read-only for your company now\. It stays on this phone/,
  );
  unmount();
  render(<OfflineApp />);
  expect(await screen.findByText(/Waiting changes stay on this phone for now/)).toBeTruthy();
  expect(screen.getByText(/is sent when your company can save again/)).toBeTruthy();
});

it("tells how many changes are kept after a sign-out or a suspended company, never what they are (DL-5264)", async () => {
  hasPack = false;
  queue = [1, 2].map(
    (n) => ({ seq: n, id: `c${n}`, kind: "payment", jobNumber: "PD-1" }) as QueueItem,
  );
  const { unmount } = render(<OfflineWipe when="suspended" />);
  const words = (await screen.findByText(/2 changes not sent yet are kept/)).textContent;
  expect(words).toMatch(/They go out when HomeDesk is on again for your company/);
  expect(words).not.toMatch(/PD-1/);
  unmount();
  render(<OfflineApp />);
  expect(await screen.findByText(/2 changes not sent yet are kept on this phone/)).toBeTruthy();
});
