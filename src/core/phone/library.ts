// "#phone-library" on the server and in tests: the number plans of all countries, always there. A
// browser gets library.browser.ts instead (package.json, "imports").
import { full, type PhoneLibrary } from "./library-full";

export const phoneLibrary = (): PhoneLibrary | null => full;
export const loadPhoneLibrary = async (): Promise<boolean> => true;
