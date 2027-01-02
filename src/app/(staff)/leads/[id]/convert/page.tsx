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
import { isOpen, isUuid } from "@/modules/leads/model";
import { loadLead } from "@/modules/leads/server/data";
import { entryFormProps } from "@/modules/leads/server/entry";
import "@/modules/leads/components/leads.css";
import { abandonJobFile, listPeople, prepareJobFile, setCustomValue } from "../../../jobs/actions";
import { convertLead } from "../../actions";

export const metadata: Metadata = {
  title: `${t("leads.convert.title")} · ${t("shell.product.name")}`,
};

/**
 * "Interested — convert now" (Phase 2 section 4.3): First entry with the lead's mobile and name
 * filled in. Saving it records the request as any First entry does, then links the lead to the
 * new job and closes it as Converted.
 */
export default async function ConvertLeadPage({ params }: { params: Promise<{ id: string }> }) {
  const me = await requireStaff("jobs.create_first_entry");
  const { id } = await params;
  if (!isUuid(id)) notFound();
  const lead = await loadLead(await userClient(), id);
  if (!lead) notFound();
  if (!isOpen(lead.status) || !lead.can_work)
    return (
      <p className="app-empty">
        {t("leads.convert.closed")}{" "}
        <Link href={`/leads/${lead.id}`}>{t("leads.convert.back")}</Link>
      </p>
    );
  const props = await entryFormProps(me);
  const loyaltyOn = await moduleOn("loyalty");
  if (!props) return <p className="app-empty">{t("leads.convert.noWorkspaces")}</p>;
  return (
    <AddressSetupProvider {...await getAddressSetup(me.tenantId)}>
      <p className="leads-notice leads-notice--top" role="status">
        {t("leads.convert.notice", { name: lead.name ?? t("leads.list.noName") })}
      </p>
      <FirstEntryForm
        {...props}
        initialWorkspaceId={
          props.workspaces.some((w) => w.id === lead.workspace_id) ? lead.workspace_id : null
        }
        initialMobile={lead.mobile ?? ""}
        initialName={lead.name ?? ""}
        submit={convertLead.bind(null, lead.id)}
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
