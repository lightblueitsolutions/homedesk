// "#phone-library" in a browser: the number plans come after the page stands (DL-6240).
import type { PhoneLibrary } from "./library-full";

let loaded: PhoneLibrary | null = null;
export const phoneLibrary = (): PhoneLibrary | null => loaded;

/** False when they could not be fetched (no connection): the next call tries again. */
export const loadPhoneLibrary = async (): Promise<boolean> => {
  try {
    loaded ??= (await import("./library-full")).full;
    return true;
  } catch {
    return false;
  }
};
