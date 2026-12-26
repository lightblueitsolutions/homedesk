import { afterEach, beforeEach, expect, it, vi } from "vitest";
import { readBillPhoto, READER_IDLE_MS } from "./reader";

const worker = {
  setParameters: vi.fn(async () => undefined),
  recognize: vi.fn(async () => ({ data: { blocks: [], text: "" } })),
  terminate: vi.fn(async () => undefined),
};
const createWorker = vi.hoisted(() => vi.fn());
vi.mock("tesseract.js", () => ({ createWorker, OEM: {}, PSM: {} }));
vi.mock("./photo", () => ({ readyToRead: async () => ({}), enlarge: () => ({}) }));

beforeEach(() => {
  vi.useFakeTimers();
  createWorker.mockReset().mockImplementation(async () => worker);
  worker.terminate.mockClear();
});
afterEach(() => vi.useRealTimers());

const read = () => readBillPhoto(new Blob(), "INV-1", new AbortController().signal);

it("lets the reader go after a while without a photo, and opens it again for the next one", async () => {
  await read();
  await vi.advanceTimersByTimeAsync(READER_IDLE_MS - 1000);
  await read(); // A second photo soon after: the same reader, and the wait starts again.
  await vi.advanceTimersByTimeAsync(READER_IDLE_MS - 1000);
  expect(createWorker).toHaveBeenCalledTimes(1);
  expect(worker.terminate).not.toHaveBeenCalled();
  await vi.advanceTimersByTimeAsync(2000);
  expect(worker.terminate).toHaveBeenCalledTimes(1);
  await read();
  expect(createWorker).toHaveBeenCalledTimes(2);
});
