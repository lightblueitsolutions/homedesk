import { t } from "@/core/i18n";
import { Card } from "@/core/ui";
import { AiSwitch } from "./AiForms";

/**
 * A role's one AI setting in Role Master, "AI assistant (MCP)" (standard 6.1 §22.5): No by default
 * for every role, new and copied included, and always Yes for the Super Admin's role. Saved on its
 * own, on any role, built-in roles included (like a sign-in rule, it is not a permission). Yes
 * gives the role's users "AI Assistant" in their own menu, where each person switches it on for
 * themself. No ends the connections of everyone on the role at once. When the company's plan does
 * not include AI Assistant the setting is locked, with a short note (it can still be set to No).
 */
export function RoleAiAssistant({
  roleId,
  on,
  isOwnerRole,
  planOk,
}: {
  roleId: string;
  on: boolean;
  isOwnerRole: boolean;
  planOk: boolean;
}) {
  const note = isOwnerRole
    ? t("aiAssistant.role.ownerNote")
    : planOk
      ? null
      : t("aiAssistant.role.planNote");
  return (
    <Card title={t("aiAssistant.role.title")} subtitle={t("aiAssistant.role.help")}>
      <div className="aia-stack" data-testid="role-ai-assistant">
        <AiSwitch
          kind="role"
          roleId={roleId}
          checked={on}
          disabled={isOwnerRole || (!planOk && !on)}
          label={t("aiAssistant.role.switchLabel")}
          hint={t("aiAssistant.role.switchHelp")}
          testId="role-ai-switch"
        />
        {note ? (
          <p className="aia-note" data-testid={isOwnerRole ? "role-ai-owner" : "role-ai-plan"}>
            {note}
          </p>
        ) : null}
      </div>
    </Card>
  );
}
