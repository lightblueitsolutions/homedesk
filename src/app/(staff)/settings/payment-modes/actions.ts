"use server";

import { can, getAccess } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { type ActionResult, paymentModeActions } from "@/modules/payment-modes/actions";
import type { PaymentMode } from "@/modules/payment-modes/model";
import { supabasePaymentModesStore } from "@/modules/payment-modes/supabase-store";

// Server actions for the payment modes screen. Each one reads who is signed in from the database
// for this request, checks "Manage settings" on the server, and writes as that person, so the
// database checks it all again (Playbook 10.2).

async function actionsForRequest() {
  const access = await getAccess();
  if (!access || access.kind !== "staff") return null;
  const store = supabasePaymentModesStore(await userClient(), access.tenantId);
  return paymentModeActions({ store, hasPermission: async (key) => can(access, key) });
}

const notSignedIn: ActionResult = { ok: false, errorKey: "notAllowed" };

export async function addPaymentMode(input: unknown): Promise<ActionResult> {
  return (await actionsForRequest())?.add(input) ?? notSignedIn;
}
export async function setPaymentModeActive(input: unknown): Promise<ActionResult> {
  return (await actionsForRequest())?.setActive(input) ?? notSignedIn;
}
export async function setPaymentModeCashLike(input: unknown): Promise<ActionResult> {
  return (await actionsForRequest())?.setCashLike(input) ?? notSignedIn;
}
export async function renamePaymentMode(input: unknown): Promise<ActionResult> {
  return (await actionsForRequest())?.rename(input) ?? notSignedIn;
}
export async function deletePaymentMode(input: unknown): Promise<ActionResult> {
  return (await actionsForRequest())?.remove(input) ?? notSignedIn;
}

/** Every staff member of the company may read the modes (needed to record a payment). */
export async function listPaymentModes(): Promise<PaymentMode[]> {
  const access = await getAccess();
  if (!access || access.kind !== "staff") return [];
  return supabasePaymentModesStore(await userClient(), access.tenantId).list();
}
