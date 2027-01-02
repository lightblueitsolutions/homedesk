import { act, renderHook } from "@testing-library/react";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { useLater } from "./use-later";

beforeEach(() => void vi.useFakeTimers());
afterEach(() => void vi.useRealTimers());
const wait = (ms: number) => act(async () => void (await vi.advanceTimersByTimeAsync(ms)));

describe("a part whose code comes after the page (DL-5751)", () => {
  it("comes by itself once the page stands, and only once", async () => {
    const load = vi.fn(async () => "window");
    const { result, rerender } = renderHook(({ on }) => useLater(load, on), {
      initialProps: { on: false },
    });
    await wait(500);
    expect(load).not.toHaveBeenCalled();
    await wait(1_000);
    expect(result.current).toEqual({ part: "window", failed: false });
    rerender({ on: true });
    await wait(2_000);
    expect(load).toHaveBeenCalledTimes(1);
  });

  it("comes at once when it is wanted earlier", async () => {
    const load = vi.fn(async () => "window");
    const { result } = renderHook(() => useLater(load, true));
    expect(result.current.part).toBeNull();
    await wait(0);
    expect(result.current.part).toBe("window");
  });

  it("says when it could not come, and tries again when it is wanted again", async () => {
    const load = vi.fn().mockRejectedValueOnce(new Error("offline")).mockResolvedValue("window");
    const { result, rerender } = renderHook(({ on }) => useLater(load, on), {
      initialProps: { on: true },
    });
    await wait(0);
    expect(result.current).toEqual({ part: null, failed: true });
    rerender({ on: false });
    rerender({ on: true });
    await wait(0);
    expect(result.current).toEqual({ part: "window", failed: false });
  });
});
