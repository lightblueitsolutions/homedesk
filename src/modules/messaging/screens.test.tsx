import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { act, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { MessagesPanel } from "./components/MessagesPanel";
import { NotificationBell } from "./components/NotificationBell";
import { keepDismissedAlerts } from "./dismissed";
import { RatingForm } from "./components/RatingForm";
import { RatingSettingsScreen } from "./components/RatingSettingsScreen";
import type { MessagesPanelData } from "./server/data";

const push = vi.fn();
let pathname = "/";
vi.mock("next/navigation", () => ({
  useRouter: () => ({ push, refresh: vi.fn() }),
  usePathname: () => pathname,
}));

const id = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;

const panel = (over: Partial<MessagesPanelData> = {}): MessagesPanelData => ({
  can_message: true,
  has_mobile: true,
  is_completed: false,
  is_cancelled: false,
  ratings_on: true,
  templates: [
    { id: id(1), name: "Job received", when_used: "job_received" },
    { id: id(2), name: "Completed with rating link", when_used: "completed_rating" },
  ],
  log: [],
  rating_link: null,
  is_rated: false,
  rating: null,
  google_prompt: false,
  has_review_link: false,
  tracking_link_live: false,
  ...over,
});

const actions = () => ({
  openTemplate: vi.fn(async () => ({
    ok: true as const,
    data: { url: "https://wa.me/919811100001?text=Hi", text: "Hi Asha", empty: ["amount due"] },
  })),
  sendRatingLink: vi.fn(async () => ({
    ok: true as const,
    data: { url: "https://wa.me/919811100001?text=Rate", text: "Rate us", empty: [] },
  })),
  openGoogleReview: vi.fn(async () => ({
    ok: false as const,
    errors: ["no_review_link" as const],
  })),
});

describe("Messages panel", () => {
  it("shows a button per template and opens WhatsApp only from the preview", async () => {
    const a = actions();
    render(<MessagesPanel jobId={id(9)} panel={panel()} timeZone="Asia/Kolkata" actions={a} />);
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Job received" }));
    });
    expect(a.openTemplate).toHaveBeenCalledWith(
      { jobId: id(9), templateId: id(1) },
      expect.any(String),
    );
    const open = await screen.findByRole("link", { name: "Open WhatsApp" });
    expect(open.getAttribute("href")).toBe("https://wa.me/919811100001?text=Hi");
    expect(open.getAttribute("target")).toBe("_blank");
    expect(open.getAttribute("rel")).toContain("noopener");
    expect(screen.getByText("Hi Asha")).toBeTruthy();
    expect(screen.getByText(/These parts are blank in this message: amount due/)).toBeTruthy();
  });

  it("lists a tracking link sent from the dispatch screen in the log (DL-137)", () => {
    render(
      <MessagesPanel
        jobId={id(9)}
        panel={panel({
          log: [
            {
              kind: "tracking_link",
              template_name: null,
              when_used: null,
              by: "Reception",
              at: "2026-11-23T05:00:00Z",
            },
          ],
        })}
        timeZone="Asia/Kolkata"
        actions={actions()}
      />,
    );
    expect(screen.getByText("Tracking link sent from Dispatch")).toBeTruthy();
  });

  it("has no rating link before Completed, and offers it after", () => {
    const { rerender } = render(
      <MessagesPanel jobId={id(9)} panel={panel()} timeZone="Asia/Kolkata" actions={actions()} />,
    );
    expect(screen.queryByRole("button", { name: "Send rating link" })).toBeNull();
    expect(screen.queryByRole("button", { name: "Completed with rating link" })).toBeNull();
    expect(screen.getByText(/once the job is Completed/)).toBeTruthy();
    rerender(
      <MessagesPanel
        jobId={id(9)}
        panel={panel({ is_completed: true })}
        timeZone="Asia/Kolkata"
        actions={actions()}
      />,
    );
    expect(screen.getByRole("button", { name: "Send rating link" })).toBeTruthy();
    expect(screen.getByRole("button", { name: "Completed with rating link" })).toBeTruthy();
  });

  it("does not offer a rating link for a rated job, and shows the stars to those allowed", () => {
    render(
      <MessagesPanel
        jobId={id(9)}
        panel={panel({
          is_completed: true,
          is_rated: true,
          rating: {
            product: null,
            driver: null,
            service: 5,
            lowest: 5,
            comment: "Kind",
            at: "2026-11-23T05:00:00Z",
          },
          google_prompt: true,
          has_review_link: true,
        })}
        timeZone="Asia/Kolkata"
        actions={actions()}
      />,
    );
    expect(screen.queryByRole("button", { name: "Send rating link" })).toBeNull();
    expect(screen.getByText("5 of 5 stars")).toBeTruthy();
    expect(screen.getByRole("button", { name: "Share Google review link" })).toBeTruthy();
  });

  it("asks for a branch Google review link when there is none", () => {
    render(
      <MessagesPanel
        jobId={id(9)}
        panel={panel({
          is_completed: true,
          is_rated: true,
          google_prompt: true,
          has_review_link: false,
        })}
        timeZone="Asia/Kolkata"
        actions={actions()}
      />,
    );
    expect(screen.getByText("Add a Google review link in branch settings.")).toBeTruthy();
  });

  it("explains why someone cannot message", () => {
    render(
      <MessagesPanel
        jobId={id(9)}
        panel={panel({ can_message: false })}
        timeZone="Asia/Kolkata"
        actions={actions()}
      />,
    );
    expect(screen.queryByRole("button", { name: "Job received" })).toBeNull();
    expect(screen.getByText(/Only staff on this job/)).toBeTruthy();
  });

  it("shows the database's refusal in plain words", async () => {
    const a = actions();
    render(
      <MessagesPanel
        jobId={id(9)}
        panel={panel({
          is_completed: true,
          is_rated: true,
          google_prompt: true,
          has_review_link: true,
        })}
        timeZone="Asia/Kolkata"
        actions={a}
      />,
    );
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Share Google review link" }));
    });
    expect((await screen.findByRole("alert")).textContent).toContain("Add a Google review link");
  });
});

describe("Messages panel: links the customer already has (review S1)", () => {
  const openLink = {
    sent_at: "2026-11-23T05:00:00Z",
    expires_at: "2026-11-30T05:00:00Z",
    state: "open" as const,
  };

  it("asks before a new rating link replaces the one the customer has", async () => {
    const a = actions();
    render(
      <MessagesPanel
        jobId={id(9)}
        panel={panel({ is_completed: true, rating_link: openLink })}
        timeZone="Asia/Kolkata"
        actions={a}
      />,
    );
    fireEvent.click(screen.getByRole("button", { name: "Send rating link" }));
    expect(a.sendRatingLink).not.toHaveBeenCalled();
    const dialog = await screen.findByRole("dialog");
    expect(dialog.textContent).toContain("the earlier link stops working");
    fireEvent.click(screen.getByRole("button", { name: "Cancel" }));
    expect(a.sendRatingLink).not.toHaveBeenCalled();
    fireEvent.click(screen.getByRole("button", { name: "Completed with rating link" }));
    expect(a.openTemplate).not.toHaveBeenCalled();
    await act(async () => {
      fireEvent.click(await screen.findByRole("button", { name: "Send a new link" }));
    });
    expect(a.openTemplate).toHaveBeenCalledWith(
      { jobId: id(9), templateId: id(2) },
      expect.any(String),
    );
  });

  it("asks before the tracking message replaces a live tracking link", async () => {
    const a = actions();
    const tracking = { id: id(4), name: "On the way", when_used: "dispatched_tracking" };
    render(
      <MessagesPanel
        jobId={id(9)}
        panel={panel({ tracking_link_live: true, templates: [tracking] })}
        timeZone="Asia/Kolkata"
        actions={a}
      />,
    );
    fireEvent.click(screen.getByRole("button", { name: "On the way" }));
    expect(a.openTemplate).not.toHaveBeenCalled();
    expect((await screen.findByRole("dialog")).textContent).toContain("tracking link");
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Send a new link" }));
    });
    expect(a.openTemplate).toHaveBeenCalledWith(
      { jobId: id(9), templateId: id(4) },
      expect.any(String),
    );
  });

  it("sends straight away when no link is live", async () => {
    const a = actions();
    render(
      <MessagesPanel
        jobId={id(9)}
        panel={panel({ is_completed: true })}
        timeZone="Asia/Kolkata"
        actions={a}
      />,
    );
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Send rating link" }));
    });
    expect(a.sendRatingLink).toHaveBeenCalledTimes(1);
  });
});

describe("Bell", () => {
  const items = [
    {
      id: id(1),
      event_key: "jobs.pending_lead_waiting",
      params: { job_number: "PD-000123", workspace: "Pharmacy delivery" },
      link_path: `/jobs/${id(5)}`,
      created_at: new Date().toISOString(),
      read_at: null,
    },
    {
      id: id(2),
      event_key: "jobs.job_assigned",
      params: { job_number: "LS-000004" },
      link_path: "//evil.example",
      created_at: new Date().toISOString(),
      read_at: "2026-11-23T00:00:00Z",
    },
  ];
  let calls: { url: string; init?: RequestInit }[];

  beforeEach(() => {
    window.localStorage.clear();
    calls = [];
    push.mockReset();
    pathname = "/";
    vi.stubGlobal(
      "fetch",
      vi.fn(async (url: string, init?: RequestInit) => {
        calls.push({ url, init });
        return new Response(JSON.stringify({ items, unread: 1 }), { status: 200 });
      }),
    );
  });
  afterEach(() => vi.unstubAllGlobals());

  it("shows the unread count and a prominent pending lead alert", async () => {
    render(<NotificationBell />);
    expect(await screen.findByRole("button", { name: "Notifications, 1 unread" })).toBeTruthy();
    const alert = await screen.findByRole("alert");
    expect(alert.textContent).toContain("Pending lead waiting: PD-000123");
  });

  it("stays away on the next page after Dismiss; the count stays, and the next reminder shows", async () => {
    const waiting = [items[0]!, { ...items[0]!, id: id(3) }];
    let list: unknown[] = waiting;
    vi.stubGlobal(
      "fetch",
      vi.fn(async () => new Response(JSON.stringify({ items: list, unread: 2 }), { status: 200 })),
    );
    const first = render(<NotificationBell />);
    await screen.findByRole("alert");
    fireEvent.click(screen.getByRole("button", { name: "Dismiss" }));
    expect(screen.queryByRole("alert")).toBeNull();
    first.unmount();

    // Another page: the same two leads are still waiting.
    const second = render(<NotificationBell />);
    expect(await screen.findByRole("button", { name: "Notifications, 2 unread" })).toBeTruthy();
    expect(screen.queryByRole("alert")).toBeNull();
    second.unmount();

    // The next reminder is a new notification.
    list = [
      {
        ...items[0]!,
        id: id(4),
        event_key: "jobs.pending_lead_reminder",
        params: { job_number: "PD-000123", workspace: "Pharmacy delivery", minutes: 10 },
      },
      ...waiting,
    ];
    render(<NotificationBell />);
    expect((await screen.findByRole("alert")).textContent).toContain("PD-000123");
  });

  it("goes from the other tabs of the device too, and another person's Dismiss brings nothing back", async () => {
    render(<NotificationBell />);
    await screen.findByRole("alert");
    // The other tab's Dismiss, then someone else's on the same device.
    keepDismissedAlerts([id(1)]);
    keepDismissedAlerts([id(77)]);
    await act(async () => {
      window.dispatchEvent(new Event("focus"));
    });
    await waitFor(() => expect(screen.queryByRole("alert")).toBeNull());
  });

  it("no second alert on the workspace home, which has its own", async () => {
    pathname = "/jobs";
    render(<NotificationBell />);
    await screen.findByRole("button", { name: "Notifications, 1 unread" });
    expect(screen.queryByRole("alert")).toBeNull();
  });

  it("opening a notification marks it read and goes to the record; outside links go nowhere", async () => {
    render(<NotificationBell />);
    fireEvent.click(await screen.findByRole("button", { name: "Notifications, 1 unread" }));
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: /Job assigned to you: LS-000004/ }));
    });
    expect(push).not.toHaveBeenCalled();
    fireEvent.click(screen.getByRole("button", { name: /Notifications/ }));
    await act(async () => {
      fireEvent.click(screen.getAllByRole("button", { name: /PD-000123/ })[0]!);
    });
    expect(push).toHaveBeenCalledWith(`/jobs/${id(5)}`);
    const marked = calls.find((c) => c.init?.method === "POST");
    expect(JSON.parse(String(marked?.init?.body))).toEqual({ ids: [id(1)] });
  });
});

describe("Rating page form", () => {
  afterEach(() => vi.unstubAllGlobals());

  it("a product delivery asks Product and Driver, and needs both", async () => {
    const fetchMock = vi.fn(
      async () => new Response(JSON.stringify({ state: "thanks" }), { status: 200 }),
    );
    vi.stubGlobal("fetch", fetchMock);
    render(
      <RatingForm
        code={"c".repeat(32)}
        trade="Demo Healthcare"
        date="23 November 2026"
        workspaceType="product_delivery"
      />,
    );
    expect(screen.getByText("Product")).toBeTruthy();
    expect(screen.getByText("Driver")).toBeTruthy();
    expect(screen.queryByText("Service quality")).toBeNull();
    fireEvent.click(screen.getByRole("button", { name: "Product: 5 of 5 stars" }));
    fireEvent.click(screen.getByRole("button", { name: "Send rating" }));
    expect(screen.getByRole("alert").textContent).toContain("Choose stars for every row");
    expect(fetchMock).not.toHaveBeenCalled();
    fireEvent.click(screen.getByRole("button", { name: "Driver: 4 of 5 stars" }));
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Send rating" }));
    });
    expect(fetchMock).toHaveBeenCalledTimes(1);
    const [url, init] = fetchMock.mock.calls[0] as unknown as [string, RequestInit];
    expect(url).toBe(`/api/rate/${"c".repeat(32)}`);
    expect(JSON.parse(String(init.body))).toEqual({ product: 5, driver: 4, comment: null });
    await waitFor(() => expect(screen.getByText("Thank you")).toBeTruthy());
  });

  it("a service asks one row; a used link says so", async () => {
    vi.stubGlobal(
      "fetch",
      vi.fn(async () => new Response(JSON.stringify({ state: "used" }), { status: 409 })),
    );
    render(
      <RatingForm
        code={"d".repeat(32)}
        trade="Demo Healthcare"
        date="23 November 2026"
        workspaceType="service"
      />,
    );
    expect(screen.getByText("Service quality")).toBeTruthy();
    fireEvent.click(screen.getByRole("button", { name: "Service quality: 3 of 5 stars" }));
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Send rating" }));
    });
    expect(await screen.findByText(/already been used/)).toBeTruthy();
  });
});

describe("Rating page: a replaced link (review S1)", () => {
  afterEach(() => vi.unstubAllGlobals());
  it("says a newer link was sent, not that the link is invalid", async () => {
    vi.stubGlobal(
      "fetch",
      vi.fn(async () => new Response(JSON.stringify({ state: "replaced" }), { status: 409 })),
    );
    render(
      <RatingForm
        code={"e".repeat(32)}
        trade="Demo Healthcare"
        date="23 November 2026"
        workspaceType="service"
      />,
    );
    fireEvent.click(screen.getByRole("button", { name: "Service quality: 5 of 5 stars" }));
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Send rating" }));
    });
    expect(await screen.findByText(/newer rating link/)).toBeTruthy();
  });
});

describe("Rating settings", () => {
  const initial = {
    isRatingRequestSent: true,
    ratingVisibility: "by_role" as const,
    googleReviewPromptAfter: "five_stars" as const,
    staff: [{ id: id(1), name: "Asha", isViewer: false }],
    branches: [{ id: id(3), name: "Main branch", googleReviewLink: null }],
  };

  it("the Owner names the people who see ratings with toggle switches", async () => {
    const save = vi.fn(async () => ({ ok: true as const, data: null }));
    render(<RatingSettingsScreen initial={initial} canEdit save={save} saveLink={vi.fn()} />);
    fireEvent.change(screen.getByLabelText("Ratings are shown to"), {
      target: { value: "by_named_users" },
    });
    fireEvent.click(screen.getByRole("switch", { name: "Asha" }));
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Save who sees ratings" }));
    });
    expect(save).toHaveBeenCalledWith(
      {
        isRatingRequestSent: true,
        googleReviewPromptAfter: "five_stars",
        ratingVisibility: "by_named_users",
        viewers: [{ staffId: id(1), isEnabled: true }],
      },
      expect.any(String),
    );
    expect(await screen.findByText("Saved")).toBeTruthy();
  });

  it("others see the settings but cannot change them", () => {
    render(
      <RatingSettingsScreen initial={initial} canEdit={false} save={vi.fn()} saveLink={vi.fn()} />,
    );
    expect(screen.queryByRole("button", { name: /^Save/ })).toBeNull();
    expect(screen.getByText("Only the Super Admin can change these settings.")).toBeTruthy();
  });
});
