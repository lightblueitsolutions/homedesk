import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { formatClockTime, formatShortDate } from "@/core/dates";
import { checkLink } from "@/core/auth/links";
import { AuthFrame } from "@/modules/access/ui/AuthFrame";
import { LinkForm } from "@/modules/access/ui/LinkForm";

// The link itself is the secret: never indexed, never sent on to other sites.
export const metadata: Metadata = {
  robots: { index: false, follow: false },
  referrer: "no-referrer",
};

export default async function LinkPage({ params }: { params: Promise<{ token: string }> }) {
  const { token } = await params;
  const info = await checkLink(token);
  if (!info.valid) {
    return (
      <AuthFrame title={t("access.link.invalidTitle")} subtitle={t("access.link.invalidBody")}>
        <a className="auth-link" href="/sign-in">
          {t("access.link.goToSignIn")}
        </a>
      </AuthFrame>
    );
  }
  const owner = info.purpose === "owner_setup";
  const platform = info.purpose === "platform_setup";
  const title =
    info.purpose === "password_reset"
      ? t("access.link.resetTitle")
      : owner
        ? t("access.link.ownerTitle")
        : platform
          ? t("platform.users.linkTitle")
          : t("access.link.setupTitle");
  return (
    <AuthFrame
      title={title}
      subtitle={t("access.link.greeting", {
        name: info.fullName ?? "",
        company: info.company ?? "",
      })}
    >
      {!owner ? (
        <p className="auth-help">
          {t("access.link.usernameIs", { username: info.username ?? "" })}
        </p>
      ) : null}
      {info.expiresAt ? (
        <p className="auth-help">
          {t("access.link.validUntil", {
            time: `${formatShortDate(new Date(info.expiresAt))}, ${formatClockTime(new Date(info.expiresAt))}`,
          })}
        </p>
      ) : null}
      <LinkForm
        token={token}
        chooseUsername={owner}
        signInPath={platform ? "/platform/sign-in" : "/sign-in"}
      />
    </AuthFrame>
  );
}
