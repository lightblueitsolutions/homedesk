import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { RulesScreen } from "@/modules/earnings/components/RulesScreen";
import type { Leaver, Options, RuleRow } from "@/modules/earnings/model";
import { loadMoneySettings } from "@/modules/money/server/data";
import { continuePlan, loadRule, previewRule, saveRule, setRuleActive } from "../actions";

export const metadata: Metadata = {
  title: `${t("earnings.rules.title")} · ${t("shell.product.name")}`,
};

/** Incentive rules: the Owner (or a role with "Manage incentive rules"). The database decides. */
export default async function IncentiveRulesPage() {
  const me = await requireStaff();
  const db = await userClient();
  const [settings, rules, options, leavers] = await Promise.all([
    loadMoneySettings(db, me.tenantId),
    db.rpc("earnings_rules"),
    db.rpc("earnings_options"),
    me.isOwner ? db.rpc("earnings_leavers") : null,
  ]);
  return (
    <RulesScreen
      rules={(rules.data as RuleRow[] | null) ?? null}
      leavers={(leavers?.data as Leaver[] | null) ?? []}
      options={(options.data as Options | null) ?? null}
      currency={settings.currency}
      actions={{
        loadRule,
        save: saveRule,
        setActive: setRuleActive,
        continuePlan,
        preview: previewRule,
      }}
    />
  );
}
