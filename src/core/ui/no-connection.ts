import { t } from "@/core/i18n";
import { wentToSignIn } from "./ended-sign-in";
import { toast } from "./toast";

/** For a list or a photo that could not be fetched: the page stays and says why (DL-6225). */
export const sayNoConnection = (): void => {
  void wentToSignIn().then((left) => {
    if (!left) toast.error(t("core.errors.noAnswerRead"));
  });
};

/** The answer of one read, or null (and the reason on screen) when none came back. */
export const readOrSay = <T>(read: Promise<T>): Promise<T | null> =>
  read.catch(() => {
    sayNoConnection();
    return null;
  });
