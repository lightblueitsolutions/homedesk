import type { Metadata } from "next";
import type { ReactNode } from "react";

export const dynamic = "force-dynamic";

// Customer pages reached by a random link (tracking now; rating, wallet, booking later). Nobody
// signs in; nothing is indexed; the link never travels to other websites.
export const metadata: Metadata = {
  robots: { index: false, follow: false },
  referrer: "no-referrer",
};

export default function PublicLayout({ children }: { children: ReactNode }) {
  return children;
}
