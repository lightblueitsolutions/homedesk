/** The address of the throwaway database; anything not on this computer is refused. */
export function throwawayDatabase(): string {
  const url = process.env.DATABASE_URL;
  if (!url) throw new Error("DATABASE_URL is not set");
  if (!["127.0.0.1", "localhost", "[::1]"].includes(new URL(url).hostname))
    throw new Error("These tests change data: only a database on this computer is allowed");
  return url;
}
