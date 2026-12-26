import { cookies } from "next/headers";
import { isSameOrigin, visitorIp } from "@/core/auth/request";
import { isUuid, reply } from "@/core/auth/route";
import { ipBucket, isBookingCode, MAX_PHOTO_BYTES } from "@/modules/booking/model";
import { SESSION_COOKIE, addPhoto } from "@/modules/booking/server/public";
import { cleanJpeg } from "@/modules/booking/server/jpeg";
import { bookingAttempts } from "@/modules/booking/server/throttle";

/** A photo of 4 MB takes 35 seconds on a line of 1 Mbit/s. */
const LONGEST_MS = 45_000;

/** Reads the body only up to the limit, whatever its header says, and not for ever. */
async function readUpTo(request: Request, max: number): Promise<Uint8Array | "too_big" | "failed"> {
  if (Number(request.headers.get("content-length") ?? 0) > max) return "too_big";
  const reader = request.body?.getReader();
  if (!reader) return new Uint8Array();
  const parts: Uint8Array[] = [];
  let size = 0;
  let timer: ReturnType<typeof setTimeout> | undefined;
  const late = new Promise<"late">((done) => {
    timer = setTimeout(() => done("late"), LONGEST_MS);
  });
  try {
    for (;;) {
      const next = await Promise.race([reader.read(), late]);
      if (next !== "late" && next.done) return Buffer.concat(parts);
      size += next === "late" ? 0 : next.value.length;
      if (next === "late" || size > max) {
        await reader.cancel();
        return next === "late" ? "failed" : "too_big";
      }
      parts.push(next.value);
    }
  } finally {
    clearTimeout(timer);
  }
}

const STATUS: Record<string, number> = { ok: 200, failed: 503, too_big: 413, not_a_photo: 415 };

/**
 * One photo for the request this customer just sent on the booking page (Phase 3 section 9.1,
 * DL-6420). Nobody is signed in: the link, the 30-minute session cookie and the request's own key
 * open the door, and the database decides and counts. Only a whole JPEG picture gets in, without its
 * hidden notes; it goes to the private store under a name the database makes.
 */
export async function POST(request: Request, { params }: { params: Promise<{ code: string }> }) {
  if (!isSameOrigin(request)) return reply({ error: "forbidden" }, 403);
  const { code } = await params;
  if (!isBookingCode(code)) return reply({ state: "not_found" }, 404);
  const ip = visitorIp(request.headers);
  if (!bookingAttempts.allow(ipBucket(ip))) return reply({ state: "busy" }, 429);
  const key = new URL(request.url).searchParams.get("request");
  if (!isUuid(key)) return reply({ state: "invalid" }, 400);
  if (request.headers.get("content-type") !== "image/jpeg")
    return reply({ state: "not_a_photo" }, 415);
  const state = await addPhoto((await cookies()).get(SESSION_COOKIE)?.value, ip, key, async () => {
    const bytes = await readUpTo(request, MAX_PHOTO_BYTES);
    return typeof bytes === "string" ? bytes : (cleanJpeg(bytes) ?? "not_a_photo");
  });
  return reply({ state }, STATUS[state] ?? 409);
}
