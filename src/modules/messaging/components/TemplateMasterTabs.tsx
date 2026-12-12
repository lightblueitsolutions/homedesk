"use client";
import { useState, type ReactNode } from "react";
import { PageHeader, Tabs } from "@/core/ui";
import { t } from "@/core/i18n";
import { TemplatesScreen } from "@/modules/settings/components/screens";

/**
 * Template Master (standard 6.1 §8.8, §11.5): message templates and notification templates on one
 * screen with a Type switch on the header. Customer messages (WhatsApp link texts per workspace)
 * and staff alerts (in-app and email texts per event).
 */
export function TemplateMasterTabs({
  initial,
  alerts,
}: {
  initial: "customers" | "alerts";
  alerts: ReactNode;
}) {
  const [type, setType] = useState(initial);
  const tabs = (
    <Tabs
      items={[
        { id: "customers", label: t("messaging.rules.templatesCustomer") },
        { id: "alerts", label: t("messaging.rules.templatesStaff") },
      ]}
      value={type}
      onChange={(id) => setType(id === "alerts" ? "alerts" : "customers")}
    />
  );
  if (type === "customers") return <TemplatesScreen tabs={tabs} />;
  return (
    <div className="settings-page">
      <PageHeader
        title={t("settings.templates.title")}
        breadcrumbs={[t("settings.breadcrumb")]}
        tabs={tabs}
      />
      <p className="adm-muted">{t("messaging.rules.templatesIntro")}</p>
      {alerts}
    </div>
  );
}
