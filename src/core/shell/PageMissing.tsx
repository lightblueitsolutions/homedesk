import Image from "next/image";
import { Suspense } from "react";
import { getAccess } from "@/core/auth/access";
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
async function WayOn() {
  const me = await getAccess();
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
      {framed ? null : (
        <Image src="/brand/homedesk-mark.svg" alt="HomeDesk" width={40} height={40} />
      )}
      <h1>{t("shell.missing.title")}</h1>
      <p>{t("shell.missing.body")}</p>
      <Suspense fallback={<span className="page-missing__wait" aria-hidden="true" />}>
        <WayOn />
      </Suspense>
    </Frame>
  );
}
