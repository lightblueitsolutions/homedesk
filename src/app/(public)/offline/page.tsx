import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { OfflineApp } from "@/modules/offline/components/OfflineApp";
import { abandonJobFile, prepareJobFile } from "@/app/(staff)/jobs/actions";

// The offline screen (Phase 3 section 15). The page itself holds no data and needs no sign-in to
// load: the page script keeps it so it opens without a connection, and it reads only what this
// phone saved. Sending a change still needs the person's live sign-in (every rule is checked then).
export const metadata: Metadata = {
  title: `${t("offline.title")} · ${t("shell.product.name")}`,
};

export default function OfflinePage() {
  return <OfflineApp photos={{ prepare: prepareJobFile, abandon: abandonJobFile }} />;
}
