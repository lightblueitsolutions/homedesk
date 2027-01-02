import type { CustomersServer } from "../data/supabase";
import type { CustomerListRow, DirectoryStart } from "../types";
import { handleCustomers, type Who } from "./handler";

/** As many people as the directory shows on one page. */
const FIRST_PAGE = 50;

/**
 * The customer directory as it opens, read while the server draws the page (DL-5744). It asks
 * through the same door as the browser does (`handleCustomers`), as the signed-in person, so the
 * same permission, locations and row rules decide. Null when any part could not be read: the page
 * then asks again from the browser, which shows the reason.
 */
export async function readDirectory(
  who: Who,
  repo: CustomersServer,
): Promise<DirectoryStart | null> {
  const ask = async <T>(body: Record<string, unknown>): Promise<T> => {
    const { status, body: answer } = await handleCustomers(who, repo, body);
    if (status !== 200) throw new Error("directory not read");
    return answer as T;
  };
  try {
    const list = ask<{ rows: CustomerListRow[] }>({ op: "find", params: { limit: FIRST_PAGE } });
    const [{ rows }, { extras }, branches, flagTypes] = await Promise.all([
      list,
      list.then(({ rows: people }) =>
        ask<Pick<DirectoryStart, "extras">>({ op: "listExtras", ids: people.map((r) => r.id) }),
      ),
      ask<{ rows: DirectoryStart["branches"] }>({ op: "branches" }),
      ask<{ rows: DirectoryStart["flagTypes"] }>({ op: "flagTypes" }),
    ]);
    return { rows, extras, branches: branches.rows, flagTypes: flagTypes.rows };
  } catch {
    return null;
  }
}
