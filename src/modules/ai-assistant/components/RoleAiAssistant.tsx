import Link from "next/link";
import { t } from "@/core/i18n";
import { Card } from "@/core/ui";
import { AiSwitch } from "./AiForms";

/**
 * A role's AI assistant card in Role Master (standard 6.1 §22.5). Saved on its own, on any role,
 * built-in roles included (like a sign-in rule, it is not a permission). Switching Off ends the
 * connections of everyone on the role at once. When the company switch is Off the card says so,
 * links to it, and the role switch is locked.
 */
export function RoleAiAssistant({
  roleId,
  on,
  tenantOn,
}: {
  roleId: string;
  on: boolean;
  tenantOn: boolean;
}) {
  return (
    <Card title={t("aiAssistant.role.title")} subtitle={t("aiAssistant.role.help")}>
      <div className="aia-stack" data-testid="role-ai-assistant">
        <AiSwitch
          kind="role"
          roleId={roleId}
          checked={on}
          disabled={!tenantOn}
          label={t("aiAssistant.role.switchLabel")}
          hint={t("aiAssistant.role.switchHelp")}
          testId="role-ai-switch"
        />
        {tenantOn ? null : (
          <p className="aia-note" data-testid="role-ai-tenant-off">
            {t("aiAssistant.role.tenantOff")}{" "}
            <Link href="/settings/ai-assistant" className="adm-link">
              {t("aiAssistant.role.tenantOffLink")}
            </Link>
          </p>
        )}
      </div>
    </Card>
  );
}
