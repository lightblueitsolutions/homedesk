"use server";

import { can, getAccess } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { isRequestKey } from "@/core/idempotency/key";
import {
  type ActionResult,
  MANAGE_PERMISSION,
  paymentModeActions,
} from "@/modules/payment-modes/actions";
import type { PaymentMode } from "@/modules/payment-modes/model";
import { supabasePaymentModesStore } from "@/modules/payment-modes/supabase-store";
import { maySetting } from "@/core/permissions/settings-access";

// Server actions for the payment modes screen. Each one reads who is signed in from the database
// for this request, checks "Manage settings" on the server, and writes as that person, so the
// database checks it all again (Playbook 10.2).

async function actionsForRequest(requestKey: string) {
  const access = await getAccess();
  if (!access || access.kind !== "staff") return null;
  const store = supabasePaymentModesStore(
    await userClient(),
    access.tenantId,
    isRequestKey(requestKey) ? requestKey : null,
  );
  return paymentModeActions({
    store,
    hasPermission: async (key) =>
      key === MANAGE_PERMISSION ? maySetting(access, "payment_modes", "manage") : can(access, key),
  });
}

const notSignedIn: ActionResult = { ok: false, errorKey: "notAllowed" };

export async function addPaymentMode(input: unknown, requestKey: string): Promise<ActionResult> {
  return (await actionsForRequest(requestKey))?.add(input) ?? notSignedIn;
}
export async function setPaymentModeActive(
  input: unknown,
  requestKey: string,
): Promise<ActionResult> {
  return (await actionsForRequest(requestKey))?.setActive(input) ?? notSignedIn;
}
export async function setPaymentModeCashLike(
  input: unknown,
  requestKey: string,
): Promise<ActionResult> {
  return (await actionsForRequest(requestKey))?.setCashLike(input) ?? notSignedIn;
}
export async function renamePaymentMode(input: unknown, requestKey: string): Promise<ActionResult> {
  return (await actionsForRequest(requestKey))?.rename(input) ?? notSignedIn;
}
export async function deletePaymentMode(input: unknown, requestKey: string): Promise<ActionResult> {
  return (await actionsForRequest(requestKey))?.remove(input) ?? notSignedIn;
}

/** Every staff member of the company may read the modes (needed to record a payment). */
export async function listPaymentModes(): Promise<PaymentMode[]> {
  const access = await getAccess();
  if (!access || access.kind !== "staff") return [];
  return supabasePaymentModesStore(await userClient(), access.tenantId).list();
}
