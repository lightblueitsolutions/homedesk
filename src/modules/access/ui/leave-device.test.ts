import { afterEach, expect, it, vi } from "vitest";

const drop = vi.fn(async () => undefined);
const prepare = vi.fn(async () => undefined);

afterEach(() => {
  vi.doUnmock("@/modules/offline/sync");
  vi.doUnmock("@/modules/offline/leave");
  vi.clearAllMocks();
});

type Sync = { prepareSignOut: typeof prepare };

async function ready(sync: () => Sync | Promise<Sync>) {
  vi.resetModules();
  vi.doMock("@/modules/offline/leave", () => ({ dropSavedOrders: drop }));
  vi.doMock("@/modules/offline/sync", sync);
  const { leaveDevice } = await import("./sign-out");
  return leaveDevice;
}
const leave = async (sync: () => Sync) => (await ready(sync))();

it("sends what waits and clears the phone with the offline code", async () => {
  await leave(() => ({ prepareSignOut: prepare }));
  expect(prepare).toHaveBeenCalledTimes(1);
  expect(drop).not.toHaveBeenCalled();
});

it("takes the saved orders away even when that code cannot be fetched (DL-6240)", async () => {
  await leave(() => {
    throw new Error("no connection");
  });
  expect(prepare).not.toHaveBeenCalled();
  expect(drop).toHaveBeenCalledTimes(1);
});

it("does not wait for ever when that code neither comes nor fails", async () => {
  const leaveDevice = await ready(() => new Promise<never>(() => {}));
  vi.useFakeTimers();
  let isDone = false;
  const leaving = leaveDevice().then(() => (isDone = true));
  await vi.advanceTimersByTimeAsync(3_000);
  expect(isDone).toBe(false);
  await vi.advanceTimersByTimeAsync(2_000);
  await leaving;
  expect(drop).toHaveBeenCalledTimes(1);
  vi.useRealTimers();
});
