import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { act, fireEvent, render, screen, waitFor } from "@testing-library/react";

const player = vi.hoisted(() => ({
  playSound: vi.fn(() => true),
  deviceSoundPref: vi.fn<() => "on" | "off" | null>(() => "on"),
  setDeviceSoundPref: vi.fn(),
  soundSupported: vi.fn(() => true),
  unlock: vi.fn(async () => true),
  soundUnlocked: vi.fn(() => true),
  unlockOnFirstGesture: vi.fn(() => () => {}),
}));
vi.mock("./sound/player", () => player);

let pathname = "/";
vi.mock("next/navigation", () => ({
  useRouter: () => ({ push: vi.fn(), refresh: vi.fn() }),
  usePathname: () => pathname,
}));

import { NotificationBell } from "./components/NotificationBell";
import { LeadSoundScreen } from "./components/LeadSoundScreen";

const id = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const notice = (n: number, event = "jobs.pending_lead_waiting") => ({
  id: id(n),
  event_key: event,
  params: { job_number: `PD-00000${n}`, workspace: "Pharmacy delivery", minutes: 1 },
  link_path: `/jobs/${id(90 + n)}`,
  created_at: new Date().toISOString(),
  read_at: null,
  sound: { key: "siren", volume: 60 },
});

describe("Bell sound (DL-170)", () => {
  let pages: unknown[][];
  beforeEach(() => {
    pathname = "/";
    Object.values(player).forEach((f) => f.mockClear());
    player.deviceSoundPref.mockReturnValue("on");
    vi.stubGlobal(
      "fetch",
      vi.fn(async () => {
        const items = pages.length > 1 ? pages.shift()! : pages[0]!;
        return new Response(JSON.stringify({ items, unread: items.length }), { status: 200 });
      }),
    );
  });
  afterEach(() => vi.unstubAllGlobals());

  it("rings once for a new lead or reminder, not for leads already there when the page opened", async () => {
    pages = [[notice(1)], [notice(2), notice(3, "jobs.pending_lead_reminder"), notice(1)]];
    render(<NotificationBell />);
    await screen.findByRole("button", { name: /Notifications/ });
    expect(player.playSound).not.toHaveBeenCalled();
    await act(async () => {
      window.dispatchEvent(new Event("focus"));
    });
    await waitFor(() => expect(player.playSound).toHaveBeenCalledTimes(1));
    expect(player.playSound).toHaveBeenCalledWith("siren", 60);
  });

  it("stays quiet on a device where sound is off", async () => {
    player.deviceSoundPref.mockReturnValue("off");
    pages = [[], [notice(2)]];
    render(<NotificationBell />);
    await screen.findByRole("button", { name: /Notifications/ });
    await act(async () => {
      window.dispatchEvent(new Event("focus"));
    });
    await screen.findByRole("alert");
    expect(player.playSound).not.toHaveBeenCalled();
  });

  it("the workspace home offers to turn sound on for this device", async () => {
    pathname = "/jobs";
    player.deviceSoundPref.mockReturnValue(null);
    pages = [[]];
    render(<NotificationBell />);
    fireEvent.click(await screen.findByRole("button", { name: "Turn on sound" }));
    expect(player.setDeviceSoundPref).toHaveBeenCalledWith(true);
    await waitFor(() => expect(screen.queryByRole("button", { name: "Turn on sound" })).toBeNull());
  });

  it("no offer once the device has an answer", async () => {
    pathname = "/jobs";
    player.deviceSoundPref.mockReturnValue("off");
    pages = [[]];
    render(<NotificationBell />);
    await screen.findByRole("button", { name: /Notifications/ });
    expect(screen.queryByRole("button", { name: "Turn on sound" })).toBeNull();
  });
});

describe("Pending lead sound settings (DL-170)", () => {
  const spaces = [
    {
      id: id(1),
      name: "Pharmacy delivery",
      isPendingLeadsOn: true,
      isSoundOn: true,
      sound: "chime",
      volume: 80,
      isRepeatOn: true,
      repeatMinutes: 10,
    },
    {
      id: id(2),
      name: "Home visits",
      isPendingLeadsOn: false,
      isSoundOn: true,
      sound: "chime",
      volume: 80,
      isRepeatOn: true,
      repeatMinutes: 10,
    },
  ];
  beforeEach(() => Object.values(player).forEach((f) => f.mockClear()));

  it("lists every sound with a preview, and saves the workspace's choice", async () => {
    const save = vi.fn(async () => ({ ok: true as const }));
    render(<LeadSoundScreen workspaces={spaces} canEdit save={save} />);
    const pick = screen.getByLabelText("Pharmacy delivery: Sound") as HTMLSelectElement;
    expect(pick.options.length).toBeGreaterThanOrEqual(10);
    fireEvent.change(pick, { target: { value: "siren" } });
    fireEvent.change(screen.getByLabelText("Pharmacy delivery: Volume"), {
      target: { value: "50" },
    });
    fireEvent.click(screen.getByRole("button", { name: "Play Siren" }));
    expect(player.playSound).toHaveBeenCalledWith("siren", 50);
    fireEvent.change(screen.getByLabelText("Pharmacy delivery: Repeat every"), {
      target: { value: "1" },
    });
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Pharmacy delivery: Save" }));
    });
    expect(save).toHaveBeenCalledWith(id(1), {
      is_pending_sound_on: true,
      pending_sound: "siren",
      pending_sound_volume: 50,
      is_pending_reminder_on: true,
      pending_reminder_minutes: 1,
    });
    expect(await screen.findByText("Saved.")).toBeTruthy();
  });

  it("switching sound or repeat off hides their choices; toggles, not tick boxes", () => {
    const { container } = render(<LeadSoundScreen workspaces={spaces} canEdit save={vi.fn()} />);
    fireEvent.click(screen.getByRole("switch", { name: /Pharmacy delivery: Play a sound/ }));
    expect(screen.queryByLabelText("Pharmacy delivery: Sound")).toBeNull();
    fireEvent.click(screen.getByRole("switch", { name: /Pharmacy delivery: Repeat/ }));
    expect(screen.queryByLabelText("Pharmacy delivery: Repeat every")).toBeNull();
    const kind = ["check", "box"].join("");
    expect(container.querySelectorAll(`input[type=${kind}], [role=${kind}]`).length).toBe(0);
  });

  it("a workspace without pending leads says so", () => {
    render(<LeadSoundScreen workspaces={spaces} canEdit save={vi.fn()} />);
    expect(screen.getByText(/Pending leads are off for this workspace/)).toBeTruthy();
    expect(screen.queryByLabelText("Home visits: Sound")).toBeNull();
  });

  it("this device: switch sound on and play a test", async () => {
    player.deviceSoundPref.mockReturnValue(null);
    render(<LeadSoundScreen workspaces={spaces} canEdit save={vi.fn()} />);
    fireEvent.click(screen.getByRole("switch", { name: /Sound on this device/ }));
    expect(player.setDeviceSoundPref).toHaveBeenCalledWith(true);
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Play a test sound" }));
    });
    expect(player.playSound).toHaveBeenCalledWith("chime", 80);
  });

  it("people without the setting right see but cannot save", () => {
    render(<LeadSoundScreen workspaces={spaces} canEdit={false} save={vi.fn()} />);
    expect(screen.queryByRole("button", { name: "Pharmacy delivery: Save" })).toBeNull();
    expect(screen.getByText("Only people who manage settings can change these.")).toBeTruthy();
  });
});
