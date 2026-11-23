import { describe, expect, it, vi } from "vitest";
import { fireEvent, render, screen, waitFor } from "@testing-library/react";
import { GOOGLE_MAPS_URL, MapLinkButtons } from "@/modules/jobs/components/MapLinkButtons";

describe("first entry: Google Maps link buttons", () => {
  it("pastes the copied share link into the box", async () => {
    const onPaste = vi.fn();
    Object.assign(navigator, {
      clipboard: { readText: vi.fn().mockResolvedValue("  https://maps.app.goo.gl/abc  ") },
    });
    render(<MapLinkButtons onPaste={onPaste} />);
    fireEvent.click(screen.getByRole("button", { name: "Paste link" }));
    await waitFor(() => expect(onPaste).toHaveBeenCalledWith("https://maps.app.goo.gl/abc"));
  });

  it("says how to paste by hand when the browser refuses", async () => {
    Object.assign(navigator, {
      clipboard: { readText: vi.fn().mockRejectedValue(new Error("denied")) },
    });
    render(<MapLinkButtons onPaste={() => {}} />);
    fireEvent.click(screen.getByRole("button", { name: "Paste link" }));
    expect((await screen.findByRole("status")).textContent).toMatch(/choose Paste/);
  });

  it("opens Google Maps in a new tab", () => {
    render(<MapLinkButtons onPaste={() => {}} />);
    const link = screen.getByRole("link", { name: "Open Google Maps" });
    expect(link.getAttribute("href")).toBe(GOOGLE_MAPS_URL);
    expect(link.getAttribute("target")).toBe("_blank");
    expect(link.getAttribute("rel")).toContain("noopener");
  });
});
