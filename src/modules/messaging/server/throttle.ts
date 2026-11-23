import "server-only";
import { AttemptWindow } from "@/core/auth/throttle";

/** The public rating page: at most 10 submissions a minute from one internet address. */
export const ratingAttempts = new AttemptWindow(10);
