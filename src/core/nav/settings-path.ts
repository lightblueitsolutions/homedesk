/**
 * True when the path is a Settings screen, so the menu's Settings button is lit. `elsewhere` holds
 * the addresses of the Settings screens that do not sit under /settings (staffMenu lists them).
 */
export function isSettingsPath(pathname: string, elsewhere: readonly string[]): boolean {
  return ["/settings", ...elsewhere].some(
    (href) => pathname === href || pathname.startsWith(`${href}/`),
  );
}
