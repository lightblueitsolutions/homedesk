import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { FilesScreen } from "@/modules/reports/components/FilesScreen";
import { loadFiles, loadWords } from "@/modules/reports/server/data";

export const metadata: Metadata = {
  title: `${t("reports.files.title")} · ${t("shell.product.name")}`,
};

/** The person's own files. A person without "Export data" has none, and sees none. */
export default async function Page() {
  const me = await requireStaff();
  const db = await userClient();
  const [files, words] = await Promise.all([loadFiles(db), loadWords(db, me.tenantId)]);
  return <FilesScreen files={files} words={words} />;
}
