"use client";

import { useEffect } from "react";
import { t } from "@/core/i18n";
import { Button } from "@/core/ui";
import "@/core/ui/page-missing.css";

/**
 * A page that stopped in the middle (DL-6225): the menu stays, and one button opens the page again.
 * The fault goes to the error log like any other; the person is never shown its own words.
 */
export function PageBroke({
  error,
  retry,
  framed = false,
}: {
  error: unknown;
  retry: () => void;
  framed?: boolean;
}) {
  useEffect(() => {
    console.error(error);
    if (process.env.NEXT_PUBLIC_SENTRY_DSN)
      void import("@sentry/nextjs").then((Sentry) => Sentry.captureException(error));
  }, [error]);
  const Frame = framed ? "div" : "main";
  return (
    <Frame className={framed ? "page-missing" : "page-missing page-missing--alone"} role="alert">
      <h1>{t("shell.broke.title")}</h1>
      <p>{t("shell.broke.body")}</p>
      <Button variant="primary" onClick={() => retry()}>
        {t("shell.broke.retry")}
      </Button>
    </Frame>
  );
}
