import { afterEach, expect, it, vi } from "vitest";
import { act, fireEvent, render, screen } from "@testing-library/react";
import { Toaster, toast } from "@/core/ui/toast";
import { DeskStatementScreen } from "./components/DeskStatementScreen";
import type { DeskStatement } from "./model";

vi.mock("@/core/ui/ended-sign-in", () => ({ wentToSignIn: async () => false }));

const statement = (over: Partial<DeskStatement> = {}): DeskStatement =>
  ({
    staff_id: "s1",
    staff_options: [
      { staff_id: "s1", name: "Asha" },
      { staff_id: "s2", name: "Ravi" },
    ],
    received: [],
    collected: [],
    ...over,
  }) as unknown as DeskStatement;

afterEach(() => act(() => toast.clear()));

// DL-6235: a day or a person that could not be read is not "you may not see this".
it("keeps the statement, its day and its person when the next one could not be read", async () => {
  const load = vi.fn<(q: { day: string; staffId: string | null }) => Promise<DeskStatement>>();
  load.mockRejectedValue(new Error("no connection"));
  render(<Toaster />);
  render(<DeskStatementScreen initial={statement()} day="2026-12-27" currency="INR" load={load} />);
  const day = () => screen.getByLabelText<HTMLInputElement>("Day");
  const who = () => screen.getByLabelText<HTMLSelectElement>("Desk user");
  await act(async () => fireEvent.change(day(), { target: { value: "2026-12-26" } }));
  await act(async () => fireEvent.change(who(), { target: { value: "s2" } }));
  expect(load).toHaveBeenCalledTimes(2);
  expect(day().value).toBe("2026-12-27");
  expect(who().value).toBe("s1");
  expect(screen.queryByText(/cannot see|not allowed|may not/i)).toBeNull();
  expect((await screen.findAllByText(/No answer came back/)).length).toBeGreaterThan(0);

  load.mockResolvedValue(statement({ staff_id: "s2" }));
  await act(async () => fireEvent.change(who(), { target: { value: "s2" } }));
  expect(load).toHaveBeenLastCalledWith({ day: "2026-12-27", staffId: "s2" });
  expect(who().value).toBe("s2");
});
