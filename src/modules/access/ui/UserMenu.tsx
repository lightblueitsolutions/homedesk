"use client";

import { Bot, LogOut, UserRound } from "lucide-react";
import { Button } from "@/core/ui";
import { t } from "@/core/i18n";
import { signOutHere } from "./sign-out";

/**
 * Top-bar account controls: My profile, AI Assistant (only when the company and the person's role
 * allow it, standard 6.1 §22.6) and Sign out.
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
        onClick={() => void signOutHere(signInPath)}
      />
    </span>
  );
}
