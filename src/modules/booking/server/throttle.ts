import "server-only";
import { AttemptWindow } from "@/core/auth/throttle";

/** The public booking routes: at most 30 calls a minute from one internet address (per server). */
export const bookingAttempts = new AttemptWindow(30);
