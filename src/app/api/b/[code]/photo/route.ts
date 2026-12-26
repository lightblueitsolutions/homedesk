import { cookies } from "next/headers";
import { isSameOrigin, visitorIp } from "@/core/auth/request";
import { isUuid, reply } from "@/core/auth/route";
import { ipBucket, isBookingCode, MAX_PHOTO_BYTES } from "@/modules/booking/model";
import { SESSION_COOKIE, addPhoto } from "@/modules/booking/server/public";
import { cleanJpeg } from "@/modules/booking/server/jpeg";
import { bookingAttempts } from "@/modules/booking/server/throttle";

/** Reads the body only up to the limit, whatever its header says; null when it is longer. */
async function readUpTo(request: Request, max: number): Promise<Uint8Array | null> {
  if (Number(request.headers.get("content-length") ?? 0) > max) return null;
  const reader = request.body?.getReader();
  if (!reader) return new Uint8Array();
  const parts: Uint8Array[] = [];
  let size = 0;
  for (;;) {
    const { done, value } = await reader.read();
    if (done) return Buffer.concat(parts);
    size += value.length;
    if (size > max) {
      await reader.cancel();
      return null;
    }
    parts.push(value);
  }
}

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
  const bytes = await readUpTo(request, MAX_PHOTO_BYTES);
  if (!bytes) return reply({ state: "too_big" }, 413);
  const photo = cleanJpeg(bytes);
  if (!photo) return reply({ state: "not_a_photo" }, 415);
  const state = await addPhoto((await cookies()).get(SESSION_COOKIE)?.value, ip, key, photo);
  return reply({ state }, state === "ok" ? 200 : state === "failed" ? 503 : 409);
}
