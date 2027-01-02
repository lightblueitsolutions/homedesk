import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { act, fireEvent, render, screen } from "@testing-library/react";
import { Toaster, toast } from "@/core/ui/toast";
import { RailSignOut } from "@/core/shell/RailSignOut";
import { SuspendedScreen } from "./suspended/SuspendedScreen";
import { UserMenu } from "./ui/UserMenu";

const prepareSignOut = vi.fn(async () => undefined);
vi.mock("@/modules/offline/sync", () => ({ prepareSignOut: () => prepareSignOut() }));

const replace = vi.fn();
const fetchMock = vi.fn();
const page = { company: "Example", suspendedOn: null, keptUntil: null, isSuperAdmin: false };
const places: [string, () => void][] = [
  ["top bar", () => void render(<UserMenu name="Asha" signInPath="/sign-in" />)],
  ["menu", () => void render(<RailSignOut signInPath="/sign-in" />)],
  [
    "page of a suspended company",
    () =>
      void render(<SuspendedScreen page={page as Parameters<typeof SuspendedScreen>[0]["page"]} />),
  ],
];

describe("sign out (DL-6237)", () => {
  beforeEach(() => {
    vi.stubGlobal("fetch", fetchMock);
    vi.stubGlobal("location", { ...window.location, replace });
  });
  afterEach(() => {
    act(() => toast.clear());
    vi.unstubAllGlobals();
    vi.clearAllMocks();
  });
  const press = () =>
    act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Sign out" }));
    });

  it.each(places)("from the %s stays and says so without a connection", async (_name, show) => {
    render(<Toaster />);
    show();
    fetchMock.mockRejectedValue(new TypeError("Failed to fetch"));
    await press();
    expect(screen.getByText(/You are still signed in/)).toBeTruthy();
    expect(replace).not.toHaveBeenCalled();

    // The same button works once the connection is back.
    fetchMock.mockResolvedValue(Response.json({ ok: true }));
    await press();
    expect(replace).toHaveBeenCalledWith("/sign-in?reason=signed_out");
  });
});
