import Link from "next/link";
import { t } from "@/core/i18n";
import { LEADS_ERRORS, isUuid } from "../model";

/**
 * After "convert now", when the order was saved but the lead (or follow-up call) could not be linked
 * to it (DL-603): says so, with the reason and a link to the order, instead of failing silently.
 */
export function UnlinkedNotice({ reason, jobId }: { reason?: string; jobId?: string }) {
  if (!reason) return null;
  const key = (LEADS_ERRORS as readonly string[]).includes(reason) ? reason : "failed";
  return (
    <p className="leads-notice leads-notice--top leads-notice--warn" role="alert">
      {t("leads.convert.unlinked", { reason: t(`leads.errors.${key}`) })}{" "}
      {jobId && isUuid(jobId) ? (
        <Link href={`/jobs/${jobId}`}>{t("leads.call.openJob")}</Link>
      ) : null}
    </p>
  );
}
