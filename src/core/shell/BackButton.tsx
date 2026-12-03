"use client";

import { useRouter } from "next/navigation";
import { ArrowLeft } from "lucide-react";
import { Button } from "@/core/ui";
import { t } from "@/core/i18n";

/**
 * Goes one step back in this browser's history. When there is nothing to go back to (a screen
 * opened straight from a link or the home-screen app), it goes to the person's landing page.
 */
export function BackButton({ fallbackHref }: { fallbackHref: string }) {
  const router = useRouter();
  return (
    <Button
      variant="ghost"
      size="md"
      title={t("shell.topbar.back")}
      aria-label={t("shell.topbar.back")}
      icon={<ArrowLeft size={16} />}
      onClick={() => {
        if (window.history.length > 1) router.back();
        else router.push(fallbackHref);
      }}
    />
  );
}
