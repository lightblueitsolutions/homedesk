import { afterEach, describe, expect, it, vi } from "vitest";
vi.mock("server-only", () => ({}));
import { backupSetup, backupSetupProblem } from "@/core/backup/setup";

const good = {
  POSTGRES_URL_NON_POOLING: "postgresql://x",
  BLOB_READ_WRITE_TOKEN: "t",
  BACKUP_PASSPHRASE: "twenty characters or more",
};
afterEach(() => vi.unstubAllEnvs());

describe("backup settings", () => {
  it("needs every setting and a long passphrase", () => {
    expect(backupSetup(good)?.openers).toEqual({
      passphrase: good.BACKUP_PASSPHRASE,
      publicKeys: [],
    });
    for (const name of Object.keys(good)) expect(backupSetup({ ...good, [name]: "" })).toBeNull();
    expect(backupSetup({ ...good, BACKUP_PASSPHRASE: "too short" })).toBeNull();
  });
  it("is a problem on the live site only", () => {
    for (const name of Object.keys(good)) vi.stubEnv(name, "");
    vi.stubEnv("VERCEL_ENV", "preview");
    expect(backupSetupProblem()).toBe(false);
    vi.stubEnv("VERCEL_ENV", "production");
    expect(backupSetupProblem()).toBe(true);
    for (const [name, value] of Object.entries(good)) vi.stubEnv(name, value);
    expect(backupSetupProblem()).toBe(false);
  });
});
