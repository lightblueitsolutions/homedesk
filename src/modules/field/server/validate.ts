import { isUuid } from "../model";

// Checks the shape of what a field screen sent, before anything reaches the database. The
// database checks every rule again (Playbook 10.2, 10.4).

type Body = Record<string, unknown>;
export type FieldActionName =
  | "dispatch"
  | "add_driver"
  | "start"
  | "complete"
  | "tracking_link"
  | "location"
  | "consent"
  | "history_setting";
export const FIELD_ACTIONS: readonly FieldActionName[] = [
  "dispatch",
  "add_driver",
  "start",
  "complete",
  "tracking_link",
  "location",
  "consent",
  "history_setting",
];

const optUuid = (v: unknown) => v === undefined || v === null || v === "" || isUuid(v);
const text = (v: unknown, max: number) =>
  v === undefined || v === null
    ? null
    : typeof v === "string" && v.length <= max
      ? v.trim() || null
      : undefined;

/** The payload for public.field_action, or null when the shape is wrong. */
export function fieldPayload(action: FieldActionName, b: Body): Record<string, unknown> | null {
  if (action === "location") {
    const lat = Number(b.latitude);
    const lng = Number(b.longitude);
    const acc =
      b.accuracy_m === undefined || b.accuracy_m === null ? null : Math.round(Number(b.accuracy_m));
    if (!Number.isFinite(lat) || !Number.isFinite(lng) || Math.abs(lat) > 90 || Math.abs(lng) > 180)
      return null;
    if (acc !== null && (!Number.isFinite(acc) || acc < 0)) return null;
    const at =
      typeof b.recorded_at === "string" && !Number.isNaN(Date.parse(b.recorded_at))
        ? b.recorded_at
        : null;
    return {
      latitude: Math.round(lat * 1e6) / 1e6,
      longitude: Math.round(lng * 1e6) / 1e6,
      accuracy_m: acc === null ? null : Math.min(acc, 100000),
      recorded_at: at,
    };
  }
  if (action === "consent") return typeof b.on === "boolean" ? { consent: b.on } : null;
  if (action === "history_setting") return typeof b.on === "boolean" ? { keep: b.on } : null;
  if (!isUuid(b.jobId)) return null;
  if (action === "tracking_link") return { job_id: b.jobId };
  if (action === "start") {
    // A van already out on another job needs a reason (re-review B3).
    const reason = text(b.clashReason, 300);
    if (reason === undefined) return null;
    return reason ? { job_id: b.jobId, clash_reason: reason } : { job_id: b.jobId };
  }
  if (action === "complete") {
    const note = text(b.proofNote, 1000);
    if (note === undefined) return null;
    return { job_id: b.jobId, proof_note: note };
  }
  if (action === "add_driver") {
    const [name, phone, vehicle] = [
      text(b.name, 120),
      text(b.phone, 20),
      text(b.vehicleNumber, 30),
    ];
    if (name === undefined || phone === undefined || vehicle === undefined) return null;
    return { job_id: b.jobId, name, phone, vehicle_number: vehicle };
  }
  // dispatch
  const d =
    b.dispatch && typeof b.dispatch === "object" && !Array.isArray(b.dispatch)
      ? (b.dispatch as Body)
      : null;
  if (!d) return null;
  const team = Array.isArray(d.accompanyingStaffIds) ? d.accompanyingStaffIds : [];
  if (team.length > 20 || !team.every(isUuid)) return null;
  for (const k of [
    "assignedStaffId",
    "leadWorkerId",
    "transportOptionId",
    "vehicleId",
    "driverStaffId",
    "externalDriverId",
  ])
    if (!optUuid(d[k])) return null;
  const reason = text(b.clashReason, 300);
  if (reason === undefined) return null;
  return {
    job_id: b.jobId,
    move: b.move !== false,
    clash_reason: reason,
    dispatch: {
      assigned_staff_id: d.assignedStaffId || null,
      accompanying_staff_ids: team,
      lead_worker_id: d.leadWorkerId || null,
      transport_option_id: d.transportOptionId || null,
      vehicle_id: d.vehicleId || null,
      driver_staff_id: d.driverStaffId || null,
      external_driver_id: d.externalDriverId || null,
    },
  };
}
