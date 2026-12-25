import { describe, expect, it, vi } from "vitest";
import { act, fireEvent, render, screen } from "@testing-library/react";
import type { Audience, MyAnnouncement, SentAnnouncement } from "./model";

const refresh = vi.fn();
vi.mock("next/navigation", () => ({ useRouter: () => ({ push: vi.fn(), refresh }) }));

const actions = vi.hoisted(() => ({
  sendAnnouncement: vi.fn(async () => ({
    ok: true as const,
    data: { id: "x", repeat: false, notified: 3 },
  })),
  withdrawAnnouncement: vi.fn(async () => ({ ok: true as const, data: null })),
  markAnnouncementRead: vi.fn(async () => ({ ok: true as const, data: null })),
  acknowledgeAnnouncement: vi.fn(async () => ({ ok: true as const, data: null })),
}));
vi.mock("./server/actions", () => actions);

import { AnnouncementList } from "./components/AnnouncementList";
import { ComposeForm } from "./components/ComposeForm";
import { ReadersScreen } from "./components/ReadersScreen";
import { SentList } from "./components/SentList";

const id = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const banned = ["check", "box"].join("");
const noCheckbox = (c: HTMLElement) =>
  expect(c.querySelector(`input[type="${banned}"], [role="${banned}"]`)).toBeNull();

const mine = (over: Partial<MyAnnouncement> = {}): MyAnnouncement => ({
  id: id(1),
  title: "New rota",
  message: "The rota changes on Monday.",
  mustAcknowledge: false,
  showFrom: "2026-11-23T05:00:00Z",
  showUntil: "2026-11-30T05:00:00Z",
  isShowing: true,
  sender: "Demo Owner",
  readAt: null,
  isAcknowledged: false,
  ...over,
});

const audience: Audience = {
  allBranches: false,
  branches: [
    { id: id(11), name: "Clinic" },
    { id: id(12), name: "Centre" },
  ],
  roles: [{ id: id(21), name: "Field staff" }],
};

describe("what is addressed to me", () => {
  it("dismisses an ordinary announcement with one button", async () => {
    const { container } = render(<AnnouncementList items={[mine()]} timeZone="Asia/Kolkata" />);
    noCheckbox(container);
    expect(screen.queryByRole("button", { name: "I have read this" })).toBeNull();
    await act(async () => fireEvent.click(screen.getByRole("button", { name: "Dismiss" })));
    expect(actions.markAnnouncementRead).toHaveBeenCalledWith(id(1), expect.any(String));
    expect(refresh).toHaveBeenCalled();
  });

  it('asks for "I have read this" when the sender asked for it', async () => {
    render(<AnnouncementList items={[mine({ mustAcknowledge: true })]} timeZone="Asia/Kolkata" />);
    expect(screen.queryByRole("button", { name: "Dismiss" })).toBeNull();
    await act(async () =>
      fireEvent.click(screen.getByRole("button", { name: "I have read this" })),
    );
    expect(actions.acknowledgeAnnouncement).toHaveBeenCalledWith(id(1), expect.any(String));
  });

  it("shows a finished one as read, without a button", () => {
    render(
      <AnnouncementList
        items={[mine({ readAt: "2026-11-23T06:00:00Z", isShowing: false })]}
        timeZone="Asia/Kolkata"
      />,
    );
    expect(screen.queryByRole("button")).toBeNull();
    expect(screen.getByText("Read")).toBeTruthy();
    expect(screen.getByText("Ended")).toBeTruthy();
  });

  it("says so when there is nothing", () => {
    render(<AnnouncementList items={[]} timeZone="Asia/Kolkata" />);
    expect(screen.getByText("No announcements for you right now.")).toBeTruthy();
  });

  it("shows the database's refusal in words", async () => {
    actions.markAnnouncementRead.mockResolvedValueOnce({
      ok: false,
      errors: ["not_found"],
    } as never);
    render(<AnnouncementList items={[mine()]} timeZone="Asia/Kolkata" />);
    await act(async () => fireEvent.click(screen.getByRole("button", { name: "Dismiss" })));
    expect(screen.getByRole("alert").textContent).toContain("no longer there");
  });
});

describe("the sender's form", () => {
  it("sends only with a title and a message, and asks a branch manager for a branch", async () => {
    actions.sendAnnouncement.mockClear();
    const { container } = render(<ComposeForm audience={audience} timeZone="Asia/Kolkata" />);
    noCheckbox(container);
    const send = screen.getByRole("button", { name: "Send announcement" }) as HTMLButtonElement;
    expect(send.disabled).toBe(true);
    fireEvent.change(screen.getByLabelText("Title"), { target: { value: "Rota" } });
    fireEvent.change(screen.getByLabelText("Message"), { target: { value: "Monday" } });
    expect(send.disabled).toBe(true);
    expect(screen.getByText("Switch on at least one branch.")).toBeTruthy();
    fireEvent.click(screen.getByRole("switch", { name: "Clinic" }));
    expect(send.disabled).toBe(false);
    fireEvent.click(screen.getByRole("switch", { name: /Must be acknowledged/ }));
    await act(async () => fireEvent.click(send));
    expect(actions.sendAnnouncement).toHaveBeenCalledWith(
      {
        title: "Rota",
        message: "Monday",
        branchIds: [id(11)],
        roleIds: [],
        mustAcknowledge: true,
        showFrom: "",
        showUntil: "",
      },
      expect.any(String),
    );
    expect(screen.getByRole("status").textContent).toContain("Sent");
    expect((screen.getByLabelText("Title") as HTMLInputElement).value).toBe("");
  });

  it("lets the Owner send to everyone with no branch switched on", async () => {
    actions.sendAnnouncement.mockClear();
    render(<ComposeForm audience={{ ...audience, allBranches: true }} timeZone="Asia/Kolkata" />);
    fireEvent.change(screen.getByLabelText("Title"), { target: { value: "Hello" } });
    fireEvent.change(screen.getByLabelText("Message"), { target: { value: "All" } });
    await act(async () =>
      fireEvent.click(screen.getByRole("button", { name: "Send announcement" })),
    );
    expect(actions.sendAnnouncement).toHaveBeenCalledOnce();
  });

  it("shows why a send was refused", async () => {
    actions.sendAnnouncement.mockResolvedValueOnce({
      ok: false,
      errors: ["dates_invalid"],
    } as never);
    render(<ComposeForm audience={{ ...audience, allBranches: true }} timeZone="Asia/Kolkata" />);
    fireEvent.change(screen.getByLabelText("Title"), { target: { value: "Hello" } });
    fireEvent.change(screen.getByLabelText("Message"), { target: { value: "All" } });
    await act(async () =>
      fireEvent.click(screen.getByRole("button", { name: "Send announcement" })),
    );
    expect(screen.getByRole("alert").textContent).toContain("still to come");
  });
});

const sent = (over: Partial<SentAnnouncement> = {}): SentAnnouncement => ({
  id: id(1),
  title: "New rota",
  message: "x",
  mustAcknowledge: true,
  showFrom: "2026-11-23T05:00:00Z",
  showUntil: "2026-11-30T05:00:00Z",
  state: "showing",
  sender: "Demo Owner",
  isMine: true,
  branchCount: 0,
  roleCount: 0,
  recipients: 7,
  read: 4,
  acknowledged: 3,
  ...over,
});

describe("what the sender follows", () => {
  it("shows the counts and takes an announcement down only after a second press", async () => {
    actions.withdrawAnnouncement.mockClear();
    render(<SentList items={[sent()]} timeZone="Asia/Kolkata" />);
    expect(screen.getByText("7 people")).toBeTruthy();
    expect(screen.getByText("4 read")).toBeTruthy();
    expect(screen.getByText(/3 pressed/)).toBeTruthy();
    fireEvent.click(screen.getByRole("button", { name: "Take down" }));
    expect(actions.withdrawAnnouncement).not.toHaveBeenCalled();
    await act(async () =>
      fireEvent.click(screen.getByRole("button", { name: "Yes, take it down" })),
    );
    expect(actions.withdrawAnnouncement).toHaveBeenCalledWith(id(1), expect.any(String));
  });

  it("offers no take-down for one that has ended", () => {
    render(<SentList items={[sent({ state: "withdrawn" })]} timeZone="Asia/Kolkata" />);
    expect(screen.queryByRole("button", { name: "Take down" })).toBeNull();
    expect(screen.getByText("Taken down")).toBeTruthy();
  });

  it("lists who has and has not read it", () => {
    render(
      <ReadersScreen
        timeZone="Asia/Kolkata"
        list={{
          id: id(1),
          title: "New rota",
          mustAcknowledge: false,
          readers: [
            { name: "Asha", readAt: "2026-11-23T06:00:00Z", isAcknowledged: false },
            { name: "Ben", readAt: null, isAcknowledged: false },
          ],
          others: 0,
        }}
      />,
    );
    expect(screen.getByText("Not read yet (1)")).toBeTruthy();
    expect(screen.getByText("Read (1)")).toBeTruthy();
    expect(screen.getByText("Ben")).toBeTruthy();
    expect(screen.getByText("Asha")).toBeTruthy();
  });
  it("counts people of other branches without naming them, and never says everyone has read it", () => {
    render(
      <ReadersScreen
        timeZone="Asia/Kolkata"
        list={{ id: id(1), title: "New rota", mustAcknowledge: false, readers: [], others: 7 }}
      />,
    );
    expect(screen.getByText(/It also went to 7 people/)).toBeTruthy();
    expect(screen.getByText("Everyone named here has read it.")).toBeTruthy();
    expect(screen.queryByText("Everyone it was sent to has read it.")).toBeNull();
  });
});
