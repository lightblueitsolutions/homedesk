import { BrandMark } from "@/core/ui/BrandMark";
import { Suspense } from "react";
import { getAccess } from "@/core/auth/access";
import { hasSignInCookie } from "@/core/auth/supabase";
import { t } from "@/core/i18n";
import "@/core/ui/page-missing.css";

/** The one way on: a plain link, so it works on a page that broke off too. */
const Way = ({ href, label }: { href: string; label: string }) => (
  <a className="hd-btn hd-btn--primary" href={href}>
    {t(label)}
  </a>
);

/**
 * Today for the office, the field home for field staff, the console for its own people, sign-in for
 * everybody else.
 */
export async function WayOn() {
  // A stranger at an address that is not there: the database is not asked who they are (DL-6241).
  const me = (await hasSignInCookie()) ? await getAccess() : null;
  if (!me) return <Way href="/sign-in" label="shell.missing.signIn" />;
  if (me.kind === "platform") return <Way href="/platform" label="shell.missing.console" />;
  if (me.landing === "field") return <Way href="/field" label="shell.missing.field" />;
  return <Way href="/" label="shell.missing.today" />;
}

/**
 * "This page isn't here", with one way on (DL-6224). `framed` is the page inside the menu; alone it
 * also shows the HomeDesk mark. The words are there at once; the button follows who is signed in.
 */
export function PageMissing({ framed = false }: { framed?: boolean }) {
  const Frame = framed ? "div" : "main";
  return (
    <Frame className={framed ? "page-missing" : "page-missing page-missing--alone"}>
      {framed ? null : <BrandMark size={40} alt="HomeDesk" />}
      <h1>{t("shell.missing.title")}</h1>
      <p>{t("shell.missing.body")}</p>
      <Suspense fallback={<span className="page-missing__wait" aria-hidden="true" />}>
        <WayOn />
      </Suspense>
    </Frame>
  );
}
