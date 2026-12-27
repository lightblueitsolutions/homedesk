import { act, cleanup, fireEvent, render, screen } from "@testing-library/react";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { CapturePage } from "./components/CapturePage";

const CODE = "a".repeat(43);

type Success = (p: { coords: { latitude: number; longitude: number; accuracy: number } }) => void;
type Failure = (e: { code: number; PERMISSION_DENIED: number }) => void;

function mockGeo(answer: "allow" | "deny") {
  const getCurrentPosition = vi.fn((ok: Success, no: Failure) => {
    if (answer === "allow") ok({ coords: { latitude: 9.98, longitude: 76.28, accuracy: 12 } });
    else no({ code: 1, PERMISSION_DENIED: 1 });
  });
  Object.defineProperty(navigator, "geolocation", {
    value: { getCurrentPosition },
    configurable: true,
  });
  return getCurrentPosition;
}

describe("customer location page", () => {
  let fetchMock: ReturnType<typeof vi.fn>;
  beforeEach(() => {
    fetchMock = vi.fn(
      async () => new Response(JSON.stringify({ state: "saved" }), { status: 200 }),
    );
    vi.stubGlobal("fetch", fetchMock);
    vi.spyOn(window, "close").mockImplementation(() => undefined);
  });
  afterEach(() => {
    cleanup();
    vi.unstubAllGlobals();
    vi.restoreAllMocks();
  });

  it("asks for the location on opening and saves it once allowed", async () => {
    const geo = mockGeo("allow");
    await act(async () => {
      render(<CapturePage code={CODE} state="ready" branch="Main Street Shop" />);
    });
    expect(geo).toHaveBeenCalledTimes(1);
    expect(fetchMock).toHaveBeenCalledWith(
      `/api/l/${CODE}`,
      expect.objectContaining({ method: "POST" }),
    );
    const body = JSON.parse((fetchMock.mock.calls[0]![1] as RequestInit).body as string);
    expect(body).toEqual({ latitude: 9.98, longitude: 76.28, accuracy: 12 });
    expect(screen.getByText("Thank you. Your location is saved.")).toBeTruthy();
    // Only the trade name and HomeDesk are shown.
    expect(screen.getByText("Main Street Shop")).toBeTruthy();
    expect(screen.getByText("Powered by HomeDesk")).toBeTruthy();
  });

  it("shows that a pasted link is being sent, and takes one press (DL-6235)", async () => {
    mockGeo("deny");
    let answer!: (r: Response) => void;
    fetchMock.mockImplementation(() => new Promise<Response>((done) => (answer = done)));
    await act(async () => {
      render(<CapturePage code={CODE} state="ready" branch="Branch" />);
    });
    fireEvent.change(screen.getByLabelText("Google Maps link"), {
      target: { value: "https://maps.app.goo.gl/x" },
    });
    fireEvent.click(screen.getByRole("button", { name: "Send this location" }));
    const busy = screen.getByRole<HTMLButtonElement>("button", { name: "Saving your location…" });
    expect(busy.disabled).toBe(true);
    await act(async () => answer(new Response(JSON.stringify({ state: "saved" }))));
    expect(screen.getByText("Thank you. Your location is saved.")).toBeTruthy();
  });

  it("explains a blocked location and offers a Google Maps link instead", async () => {
    mockGeo("deny");
    await act(async () => {
      render(<CapturePage code={CODE} state="ready" branch="Branch" />);
    });
    expect(screen.getByText(/Location is blocked for this page/)).toBeTruthy();
    expect(screen.getByText(/one location point, once/)).toBeTruthy();
    fireEvent.change(screen.getByLabelText("Google Maps link"), {
      target: { value: "https://maps.app.goo.gl/abc" },
    });
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Send this location" }));
    });
    const body = JSON.parse((fetchMock.mock.calls[0]![1] as RequestInit).body as string);
    expect(body).toEqual({ link: "https://maps.app.goo.gl/abc" });
    expect(screen.getByText("Thank you. Your location is saved.")).toBeTruthy();
  });

  it("does not ask when the link is used, ended or unknown", async () => {
    const geo = mockGeo("allow");
    render(<CapturePage code={CODE} state="used" branch="Branch" />);
    expect(screen.getByText("This link has already been used. Thank you.")).toBeTruthy();
    cleanup();
    render(<CapturePage code={CODE} state="expired" branch="Branch" />);
    expect(screen.getByText(/This link has ended/)).toBeTruthy();
    cleanup();
    render(<CapturePage code={CODE} state="not_found" branch={null} />);
    expect(screen.getByText("This link does not work.")).toBeTruthy();
    expect(geo).not.toHaveBeenCalled();
  });
});
