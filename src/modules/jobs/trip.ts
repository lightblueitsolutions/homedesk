// One trip: the orders one visit to a customer does together (public.trip_sheet, DL-5910..5912).

/** Where one order of a trip stands when the trip is to be sent out (app.trip_order_state). */
export type TripOrderState =
  "ended" | "out" | "stays" | "verify" | "verified" | "details" | "bill" | "ready";

export interface TripOrder {
  id: string;
  job_number: string;
  workspace_name: string;
  stage_name: string | null;
  stage_tag: string | null;
  state: TripOrderState;
  is_pending_lead: boolean;
  is_deferred: boolean;
  call_back_on: string | null;
  is_cancel_requested: boolean;
  is_cancelled: boolean;
  is_completed: boolean;
  needs_text: string | null;
  requested_on: string | null;
  requested_window: string | null;
  dispatched_at: string | null;
  transport: string | null;
  people: string[];
  driver: string | null;
}

export interface TripSheet {
  id: string;
  branch_id: string;
  branch_name: string;
  created_at: string;
  closed_at: string | null;
  customer: { id: string; name: string | null; mobile: string | null } | null;
  address: {
    id: string;
    address_text: string | null;
    pin_code: string | null;
    landmark: string | null;
  } | null;
  can_dispatch: boolean;
  orders: TripOrder[];
  /** Left out for people who may not see the order's money. */
  bill: {
    job_id: string;
    invoice: number;
    delivery_fee: number;
    grand_total: number;
    paid: number;
    balance_due: number;
  } | null;
}

const LEFT: readonly TripOrderState[] = ["ready", "bill", "details", "verified", "verify"];

/**
 * The order to open the dispatch page with: one that has not left yet, the ready ones first.
 * Sending it out sends out the rest. Null when nothing is left to send.
 */
export function tripDispatchFrom(trip: Pick<TripSheet, "can_dispatch" | "orders">): string | null {
  if (!trip.can_dispatch) return null;
  for (const state of LEFT) {
    const o = trip.orders.find((x) => x.state === state);
    if (o) return o.id;
  }
  return null;
}

/** The order that held up a trip, when a refusal names one: never the opened order itself. */
export function heldUpBy(
  e: { details?: string | null } | null | undefined,
): { id: string; number: string } | null {
  if (!e?.details?.startsWith('{"trip_order"')) return null;
  try {
    const o = (JSON.parse(e.details) as { trip_order?: { id?: unknown; job_number?: unknown } })
      .trip_order;
    return typeof o?.id === "string" &&
      /^[0-9a-f-]{36}$/.test(o.id) &&
      typeof o.job_number === "string" &&
      /^[A-Z]{2,4}-[0-9]{6,9}$/.test(o.job_number)
      ? { id: o.id, number: o.job_number }
      : null;
  } catch {
    return null;
  }
}
