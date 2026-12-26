"use client";

import { Bot, LogOut, UserRound } from "lucide-react";
import { Button } from "@/core/ui";
import { t } from "@/core/i18n";
import { postJson } from "./post";
import { prepareSignOut } from "@/modules/offline/sync";

/**
 * Top-bar account controls: My profile, AI Assistant (only when the person's role has "AI
 * assistant (MCP)" and the plan includes it, standard 6.1 §22.6) and Sign out.
 */
export function UserMenu({
  name,
  profileHref,
  aiHref,
  signInPath,
}: {
  name: string;
  profileHref?: string;
  aiHref?: string;
  signInPath: string;
}) {
  async function signOut() {
    // Offline mode: send what waits, then remove saved jobs from this phone (DL-1579).
    await prepareSignOut();
    await postJson("/api/auth/sign-out", { reason: "signed_out" });
    window.location.replace(`${signInPath}?reason=signed_out`);
  }
  return (
    <span className="app-user" title={t("access.session.signedInAs", { name })}>
      {profileHref ? (
        <a className="app-user__link" href={profileHref} title={t("access.session.myProfile")}>
          <UserRound size={18} aria-hidden="true" />
          <span className="app-user__name">{name}</span>
        </a>
      ) : (
        <span className="app-user__name">{name}</span>
      )}
      {aiHref ? (
        <a
          className="app-user__link"
          href={aiHref}
          title={t("aiAssistant.nav.mine")}
          aria-label={t("aiAssistant.nav.mine")}
          data-testid="user-menu-ai"
        >
          <Bot size={18} aria-hidden="true" />
        </a>
      ) : null}
      <Button
        variant="ghost"
        title={t("access.session.signOut")}
        icon={<LogOut size={18} />}
        onClick={signOut}
      />
    </span>
  );
}
