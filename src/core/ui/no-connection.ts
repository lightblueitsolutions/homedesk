import { t } from "@/core/i18n";
import { wentToSignIn } from "./ended-sign-in";
import { toast } from "./toast";

/** For a list or a photo that could not be fetched: the page stays and says why (DL-6225). */
export const sayNoConnection = (): void => {
  void wentToSignIn().then((left) => {
    if (!left) toast.error(t("core.errors.noAnswerRead"));
  });
};

/**
 * Opens a stored photo or file in a new tab. The tab opens in the press itself, so a phone does not
 * block it, and the link follows. When no link could be made the page says so: a press on View never
 * does nothing (DL-6236).
 */
export const openStored = async (makeLink: () => Promise<string | null>): Promise<void> => {
  const tab = window.open("", "_blank");
  try {
    const url = await makeLink();
    if (!url) {
      tab?.close();
      toast.error(t("core.errors.fileNotOpened"));
    } else if (tab) {
      tab.opener = null;
      tab.location.href = url;
    } else window.location.assign(url);
  } catch {
    tab?.close();
    sayNoConnection();
  }
};

/** The answer of one read, or null (and the reason on screen) when none came back. */
export const readOrSay = <T>(read: Promise<T>): Promise<T | null> =>
  read.catch(() => {
    sayNoConnection();
    return null;
  });
