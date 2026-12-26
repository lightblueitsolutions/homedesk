/**
 * Reads the page again as soon as the server can be reached. Without a connection the router would
 * leave for the browser's own error page, so it asks first, and again every few seconds and whenever
 * the connection comes back. After some minutes it asks less often. It stops only when it was reached
 * or when the person has gone to another page.
 */
export function refreshWhenReached(refresh: () => void, everyMs = 4000, tries = 60): void {
  const { pathname } = window.location;
  let left = tries;
  let timer = 0;
  let isAsking = false;
  const stop = () => {
    window.clearTimeout(timer);
    window.removeEventListener("online", ask);
  };
  const ask = async () => {
    if (isAsking) return;
    window.clearTimeout(timer);
    if (window.location.pathname !== pathname) return stop();
    isAsking = true;
    const isThere = await fetch("/api/version", { cache: "no-store" }).then(
      () => true,
      () => false,
    );
    isAsking = false;
    if (window.location.pathname !== pathname) return stop();
    if (!isThere) {
      timer = window.setTimeout(ask, left-- > 0 ? everyMs : everyMs * 10);
      return;
    }
    stop();
    refresh();
  };
  window.addEventListener("online", ask);
  void ask();
}
