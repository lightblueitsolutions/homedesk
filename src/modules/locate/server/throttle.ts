import "server-only";
import { AttemptWindow } from "@/core/auth/throttle";

/** The public location page: at most 10 saves a minute from one internet address (per server). */
export const captureAttempts = new AttemptWindow(10);
/** Location links sent by email: at most 10 a minute per person (per server). */
export const emailSends = new AttemptWindow(10);
