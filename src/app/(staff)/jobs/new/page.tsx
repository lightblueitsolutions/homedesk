import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { can, requireStaff } from "@/core/auth/access";
import { AddressSetupProvider } from "@/core/address/AddressForm";
import { getAddressSetup } from "@/core/address/server";
import { userClient } from "@/core/auth/supabase";
import { dayIn, shiftDay } from "@/core/regional/days";
import { moduleOn } from "@/core/auth/company-plan";
import { customersViewer } from "@/modules/customers/server/viewer";
import { loadContext, withEntryOptions } from "@/modules/jobs/server/data";
import { bookJobSlot, loadFreeSlots } from "@/modules/booking/server/actions";
import { checkEntryArea, logOutsideArea } from "@/modules/field-extras/server/actions";
import { FirstEntryForm } from "@/modules/jobs/components/FirstEntryForm";
import { freeDeliveryFor, setUrgent } from "@/modules/delivery-offers/server/actions";
import { loadCalendars } from "@/modules/branch-hours/server/data";
import {
  abandonJobFile,
  createEntry,
  listPeople,
  prepareJobFile,
  setCustomValue,
} from "../actions";
import { recordPayment, setPaymentChoices } from "../../money/actions";
import { loadPaymentModes } from "@/modules/money/server/data";
import { findReferrer, recordReferral } from "../../referrals/actions";
import "@/modules/money/components/money.css";
import { isLocateOn } from "@/modules/locate/server/data";

export const metadata: Metadata = {
  title: `${t("jobs.entry.title")} · ${t("shell.product.name")}`,
};

export default async function NewEntryPage({
  searchParams,
}: {
  searchParams: Promise<{ w?: string }>;
}) {
  const me = await requireStaff("jobs.create_first_entry");
  const { w } = await searchParams;
  const ctx = await loadContext(await userClient(), me.tenantId, me.jobBranchIds);
  if (!ctx.workspaces.length || !ctx.branches.length)
    return <p className="app-empty">{t("jobs.home.noWorkspaces")}</p>;
  const today = dayIn(ctx.settings.timeZone);
  // The last day a request may be for.
  const lastDay = shiftDay(today, 14);
  const branches = ctx.branches.filter((b) =>
    ctx.workspaces.some((x) => x.branchIds.includes(b.id)),
  );
  // "Referred by" shows only while the company has referrals on (Phase 3 section 7).
  const { data: loyalty } = await (
    await userClient()
  )
    .from("loyalty_settings")
    .select("is_referrals_on")
    .eq("tenant_id", me.tenantId)
    .maybeSingle();
  const referralsOn = Boolean((loyalty as { is_referrals_on?: boolean } | null)?.is_referrals_on);
  const locateOn = await isLocateOn(await userClient(), me.tenantId);
  const loyaltyOn = await moduleOn("loyalty");
  const calendars = await loadCalendars(
    await userClient(),
    branches.map((b) => b.id),
    today,
    lastDay,
  );
  return (
    <AddressSetupProvider {...await getAddressSetup(me.tenantId)}>
      <FirstEntryForm
        branches={branches}
        workspaces={await withEntryOptions(
          await userClient(),
          ctx.workspaces,
          can(me, "jobs.view_queue"),
        )}
        initialWorkspaceId={ctx.workspaces.some((x) => x.id === w) ? (w ?? null) : null}
        today={today}
        lastDay={lastDay}
        viewer={await customersViewer(me)}
        submit={createEntry}
        listPeople={listPeople}
        setPaymentChoices={setPaymentChoices}
        takeAdvance={
          can(me, "money.record_payment")
            ? {
                modes: await loadPaymentModes(await userClient(), me.tenantId),
                record: recordPayment,
              }
            : undefined
        }
        setUrgent={loyaltyOn ? setUrgent : undefined}
        freeDeliveryFor={loyaltyOn ? freeDeliveryFor : undefined}
        calendars={calendars}
        referral={referralsOn ? { find: findReferrer, record: recordReferral } : undefined}
        checkArea={checkEntryArea}
        logOutsideArea={logOutsideArea}
        extras={{
          setValue: setCustomValue,
          prepareUpload: prepareJobFile,
          abandonUpload: abandonJobFile,
          loadSlots: loadFreeSlots,
          bookSlot: bookJobSlot,
        }}
        locate={{ on: locateOn, countryCode: ctx.settings.countryCode }}
      />
    </AddressSetupProvider>
  );
}
