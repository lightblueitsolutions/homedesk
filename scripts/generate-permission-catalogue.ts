// Writes supabase/catalogue/permission_keys.sql from the code catalogue (standard 6.1).
// Run: npm run generate:permissions. A migration then applies the file (copy it verbatim into a
// new migration whenever the catalogue changes); 99_std_permission_catalogue checks the database.
import { writeFileSync } from "node:fs";
import { permissionCatalogueSql } from "./permission-catalogue-sql.ts";

writeFileSync("supabase/catalogue/permission_keys.sql", permissionCatalogueSql());
console.log("Wrote supabase/catalogue/permission_keys.sql");
