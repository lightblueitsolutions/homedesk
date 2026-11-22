import { mkdir } from "node:fs/promises";
import { test as setup } from "@playwright/test";
import { signIn, signedInAs, stateDir } from "./people";

// Signs in once per kind of person and saves the cookies for the browser gates.
for (const [who, person] of Object.entries(signedInAs)) {
  setup(`sign in as the ${who} test user`, async ({ baseURL }) => {
    await mkdir(stateDir, { recursive: true });
    const jar = await signIn(baseURL!, person.username, person.portal);
    await jar.storageState({ path: `${stateDir}/${who}.json` });
    await jar.dispose();
  });
}
