import type { Metadata } from "next";
import Link from "next/link";
import { notFound } from "next/navigation";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { AddressSetupProvider } from "@/core/address/AddressSetup";
import { getAddressSetup } from "@/core/address/server";
import { userClient } from "@/core/auth/supabase";
import { moduleOn } from "@/core/auth/company-plan";
import { checkEntryArea, logOutsideArea } from "@/modules/field-extras/server/actions";
import { bookJobSlot, loadFreeSlots } from "@/modules/booking/server/actions";
import { FirstEntryForm } from "@/modules/jobs/components/FirstEntryForm";
import { freeDeliveryFor, setUrgent } from "@/modules/delivery-offers/server/actions";
import { isUuid } from "@/modules/leads/model";
import { loadFollowUpItem } from "@/modules/leads/server/data";
import { entryFormProps } from "@/modules/leads/server/entry";
import { loadCall } from "@/modules/recurring/server/data";
import "@/modules/leads/components/leads.css";
import { abandonJobFile, listPeople, prepareJobFile, setCustomValue } from "../../../jobs/actions";
import { convertItem } from "../../../leads/actions";

export const metadata: Metadata = {
  title: `${t("leads.convert.title")} · ${t("shell.product.name")}`,
};

/** "Interested — convert now" on a follow-up call: First entry for the same customer. */
export default async function ConvertItemPage({ params }: { params: Promise<{ id: string }> }) {
  const me = await requireStaff("jobs.create_first_entry");
  const { id } = await params;
  if (!isUuid(id)) notFound();
  const item = await loadFollowUpItem(await userClient(), id);
  if (!item) notFound();
  if (!item.can_call)
    return (
      <p className="app-empty">
        {t("leads.convert.itemClosed")}{" "}
        <Link href={`/follow-ups/${item.id}`}>{t("leads.convert.back")}</Link>
      </p>
    );
  const props = await entryFormProps(me);
  // A reminder of a recurring order brings what was agreed.
  const plan =
    item.kind === "reminder_plan_call" ? (await loadCall(await userClient(), id))?.plan : null;
  const loyaltyOn = await moduleOn("loyalty");
  if (!props) return <p className="app-empty">{t("leads.convert.noWorkspaces")}</p>;
  return (
    <AddressSetupProvider {...await getAddressSetup(me.tenantId)}>
      <p className="leads-notice leads-notice--top" role="status">
        {t("leads.convert.itemNotice", { name: item.name ?? "" })}
      </p>
      <FirstEntryForm
        {...props}
        initialWorkspaceId={
          props.workspaces.some((w) => w.id === item.workspace_id) ? item.workspace_id : null
        }
        initialMobile={item.mobile ?? ""}
        initialName={item.name ?? ""}
        initialPlan={
          plan
            ? {
                branchId: plan.branch_id,
                addressId: plan.address_id,
                personId: plan.person_id,
                needs: plan.needs_text,
              }
            : undefined
        }
        submit={convertItem.bind(null, item.id)}
        listPeople={listPeople}
        setUrgent={loyaltyOn ? setUrgent : undefined}
        freeDeliveryFor={loyaltyOn ? freeDeliveryFor : undefined}
        checkArea={checkEntryArea}
        logOutsideArea={logOutsideArea}
        extras={{
          setValue: setCustomValue,
          prepareUpload: prepareJobFile,
          abandonUpload: abandonJobFile,
          loadSlots: loadFreeSlots,
          bookSlot: bookJobSlot,
        }}
      />
    </AddressSetupProvider>
  );
}
