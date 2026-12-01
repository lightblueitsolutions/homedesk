"use client";

import { usePathname } from "next/navigation";
import { t } from "@/core/i18n";
import type { PlatformRole } from "@/core/auth/access";
import "./platform-console.css";

interface Item {
  href: string;
  labelKey: string;
  superAdminOnly?: boolean;
}

// The console menu (Phase 4 section 3.2). The hidden onboarding page is never listed here. Support
// sees only what it may view; every page checks the role again on the server, and the database a
// third time.
const ITEMS: Item[] = [
  { href: "/platform", labelKey: "platform.nav.tenants" },
  { href: "/platform/plans", labelKey: "platform.nav.plans" },
  { href: "/platform/users", labelKey: "platform.nav.users", superAdminOnly: true },
  { href: "/platform/sms", labelKey: "platform.nav.sms", superAdminOnly: true },
];

function isCurrent(path: string, href: string): boolean {
  if (href === "/platform") return path === "/platform" || path.startsWith("/platform/tenants");
  return path === href || path.startsWith(`${href}/`);
}

export function PlatformNav({ role }: { role: PlatformRole }) {
  const path = usePathname() ?? "/platform";
  const items = ITEMS.filter((i) => role === "super_admin" || !i.superAdminOnly);
  return (
    <nav className="pc-nav" aria-label={t("platform.nav.label")}>
      <ul className="pc-nav__list">
        {items.map((i) => (
          <li key={i.href}>
            <a
              className="pc-nav__link"
              href={i.href}
              aria-current={isCurrent(path, i.href) ? "page" : undefined}
            >
              {t(i.labelKey)}
            </a>
          </li>
        ))}
      </ul>
      <span className="pc-nav__role" data-role={role}>
        {t(`platform.roles.${role}`)}
      </span>
    </nav>
  );
}
