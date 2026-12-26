"use client";

import { useEffect } from "react";
import { usePathname, useRouter } from "next/navigation";
import { SETUP_STEPS } from "../model";

/**
 * Standard 6.1 §2.5 (DL-3343): until the setup wizard's required steps are done and "Start using
 * HomeDesk" is pressed, a new company's Super Admin works only in the wizard and the screens its
 * steps open (and their own profile). Any other screen sends them back to the wizard. What anyone
 * may see is still decided on the server and in the database; this only keeps the order.
 */
const OPEN = [
  "/setup",
  "/me",
  "/settings",
  ...SETUP_STEPS.map((s) => s.path.replace(/\/new$/, "")),
];

export function setupAllows(path: string): boolean {
  return OPEN.some((p) => path === p || path.startsWith(`${p}/`));
}

export function SetupGate({ open }: { open: boolean }) {
  const path = usePathname();
  const router = useRouter();
  const blocked = open && !setupAllows(path ?? "/");
  useEffect(() => {
    if (blocked) router.replace("/setup");
  }, [blocked, router]);
  return null;
}
