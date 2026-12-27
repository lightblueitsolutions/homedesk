import { act, cleanup, fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import { afterEach, beforeEach, expect, it, vi } from "vitest";
import type { QueueItem } from "./model";

let queue: QueueItem[] = [];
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
  loadPack: async () => pack,
  listResults: async () => [],
  clearResults: vi.fn(),
  enqueue: async (q: QueueItem) => void queue.push({ ...q, seq: queue.length + 1 }),
}));
const flush = vi.fn<() => Promise<void>>(async () => undefined);
vi.mock("./sync", () => ({
  flush: () => flush(),
  queueOf: async () => [...queue],
  refreshPack: async () => pack,
  warmShell: vi.fn(),
}));

import { OfflineApp } from "./components/OfflineApp";

beforeEach(() => {
  queue = [];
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
