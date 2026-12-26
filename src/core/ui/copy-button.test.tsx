import { afterEach, describe, expect, it, vi } from "vitest";
import { fireEvent, render, screen } from "@testing-library/react";
import { CopyButton } from "./copy-button";
import { Toaster } from "./toast";

const clipboard = (writeText: (v: string) => Promise<void>) =>
  Object.defineProperty(navigator, "clipboard", { value: { writeText }, configurable: true });
afterEach(() => vi.restoreAllMocks());

describe("CopyButton", () => {
  it("names what it copies, copies exactly that and says so", async () => {
    const write = vi.fn(() => Promise.resolve());
    clipboard(write);
    render(<CopyButton value="48210937" what="User ID" />);
    fireEvent.click(screen.getByRole("button", { name: "Copy User ID" }));
    expect(await screen.findByText("Copied")).toBeTruthy();
    expect(write).toHaveBeenCalledWith("48210937");
    expect(screen.getByRole("button", { name: "Copied: User ID" })).toBeTruthy();
  });
  it("says so when the browser does not allow it", async () => {
    clipboard(() => Promise.reject(new Error("no")));
    render(
      <>
        <CopyButton value="48210937" what="User ID" />
        <Toaster />
      </>,
    );
    fireEvent.click(screen.getByRole("button", { name: "Copy User ID" }));
    expect(await screen.findByText(/could not copy/i)).toBeTruthy();
    expect(screen.queryByText("Copied")).toBeNull();
  });
});
