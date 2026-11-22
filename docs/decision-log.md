# Decision log

Entries are never edited after the fact. A changed decision gets a new entry that points to the old one.

## DL-001 · 22 Nov 2026

Question: What is the product called in names, screens and documents?
Decision: HomeDesk. It is never called "version 2" anywhere. The older product on Vercel (`homedesk1`) may be called old or v1, stays live and is never touched.
Decided by: Ibrahim (project instructions and messages)
Tier: A · Affects: everything · Supersedes: none

## DL-002 · 22 Nov 2026

Question: Which git branch is production and which is staging?
Decision: `release` is production, `main` is staging, per Playbook 5.1. Supabase's GitHub link was set to production = `main`; this conflicts and is being corrected to `release`.
Decided by: Document (Playbook 2.3, 5.1)
Tier: B · Affects: Vercel, Supabase, GitHub · Supersedes: none

## DL-003 · 22 Nov 2026

Question: Package manager and framework versions?
Decision: Next.js 16 with TypeScript (strict) and npm. Assumption 1 of the Build Brief, built as assumed.
Decided by: Assumption (Build Brief 1)
Tier: B · Affects: whole app · Supersedes: none

## DL-004 · 22 Nov 2026

Question: How is the design system wired into the app?
Decision: The design system's own bundle (components, styles, tokens, fonts) is copied unchanged into `src/core/ui/ds/`, except that its last line now attaches to the global scope instead of the browser window so it also loads on the server. Every screen imports from `@/core/ui`, which wraps it once (Playbook 12.1). The untouched originals stay in `docs/design-system/`.
Decided by: Builder convention
Tier: A · Affects: all screens · Supersedes: none

## DL-005 · 22 Nov 2026

Question: The design system has no switch control. What do we do?
Decision: Built one Toggle in `src/core/ui/toggle.tsx` using the design system's tokens: a switch with the label on the left, a toggle list with "Turn all on" and "Turn all off", and a per-row table toggle with a "Select all" toggle in the header. They render as `role="switch"`.
Decided by: Document (Playbook 12.1, 12.2)
Tier: A · Affects: all screens with on/off choices · Supersedes: none

## DL-006 · 22 Nov 2026

Question: Where does the live clock show?
Decision: Desktop staff screens only (768px and wider). Phones and the whole field module have no clock. This replaces Playbook 12.3 item 1 ("on every staff screen") for phones.
Decided by: Ibrahim (message, 22 Nov 2026: clock on desktop, skip on field and mobile)
Tier: A · Affects: top bar · Supersedes: none (conflict with Playbook 12.3 resolved in his favour)

## DL-007 · 22 Nov 2026

Question: How does the "new update available" banner know a new deployment exists?
Decision: Each deployment reports its own git commit id at `/api/version`. The open page asks every 60 seconds and when the app comes back into view; if the id differs from the one it loaded with, it shows the banner with a "Refresh now" button.
Decided by: Ibrahim (requirement) and builder convention (mechanism)
Tier: A · Affects: app shell · Supersedes: none

## DL-008 · 22 Nov 2026

Question: Which widths does the sideways-scroll test cover?
Decision: Staff screens: 360, 390, 768, every 64 from 1024 to 2560, plus 1280, 1366, 1440, 1536, 1920 (Windows laptops included). Field screens: 320, 360, 375, 390, 412, 430, 768. Playbook 6.1 plus the extra widths Ibrahim asked for.
Decided by: Ibrahim (message) and Document (Playbook 6.1)
Tier: A · Affects: CI gate G11 · Supersedes: none

## DL-009 · 22 Nov 2026

Question: Security headers before login exists?
Decision: Ship no-framing, no-sniffing, strict transport, referrer and permissions headers now, plus a minimal content security policy (no framing, no plugins, same-origin forms). The full script policy with nonces is added with the login module so it can be tested against real pages.
Decided by: Builder convention (Playbook 10.4)
Tier: B · Affects: all pages · Supersedes: none

## DL-010 · 22 Nov 2026

Question: Where does the "Pending lead" stage switch live?
Decision: Each workspace has its own "Pending leads" toggle (default off). When on, a first entry waits as a Pending lead until the department calls and confirms it. The stage screens and the job flow are built by the stages and jobs threads. Conflict: Phase 1 section 5.2 has "New" as the first stage and no pending stage; resolved in Ibrahim's favour.
Decided by: Ibrahim (requirements, 22 Nov 2026)
Tier: C · Affects: workspaces, jobs, workspace home · Supersedes: none

## DL-011 · 22 Nov 2026

Question: When are still-pending first entries cancelled?
Decision: Daily, at a time each tenant sets (tenant setting "auto-cancel time", stored in the tenant's time zone, default 3:00 AM). The scheduled run is built with the jobs module.
Decided by: Ibrahim (requirements, 22 Nov 2026)
Tier: C · Affects: tenant settings, jobs · Supersedes: none

## DL-012 · 22 Nov 2026

Question: Who may complete a job, mark it delivered and take payment?
Decision: Tenant toggle "Only the assigned field person may complete" (default off). Off: anyone whose role allows it (Phase 1 section 4.6). On: only the assigned on-field person.
Decided by: Ibrahim (requirements, 22 Nov 2026); default from Document (Phase 1 section 4.6)
Tier: C · Affects: tenant settings, jobs, money · Supersedes: none

## DL-013 · 22 Nov 2026

Question: How is "drivers may mark payment" set?
Decision: Per role, as Ibrahim asked: the "Record payments" permission on each role whose "Role is a driver" toggle is on. No separate tenant switch, so there is one place to set it.
Decided by: Ibrahim (requirements, per role); mechanism Builder convention
Tier: C · Affects: roles, money · Supersedes: none

## DL-014 · 22 Nov 2026

Question: What is the "tenant-wide permission" that lets a user see every branch (Build Brief 3.3)?
Decision: A permission key "See all branches" (access.all_branches), Owner only by default. Everyone else sees the branches they work in, the branches they manage, and the child branches of those. A "Branch" cell in the permission table is therefore stored as granted; the branch limit comes from this rule.
Decided by: Builder convention (Document: Build Brief 3.3, Phase 1 sections 1.1 and 4.8)
Tier: C · Affects: all branch-scoped data · Supersedes: none

## DL-015 · 22 Nov 2026

Question: Which core tables were added beyond Phase 1 section 14, and which tables have no tenant?
Decision: Two platform tables without a tenant: platform_admins (the separate super admin path required by Playbook 10.1 item 3) and permission_keys (catalogue of permission keys). The tenants table carries its own id as tenant_id so every tenant table separates the same way. Allow-list for the catalogue test: platform_admins, permission_keys, pincode_centres.
Decided by: Builder convention (Playbook 10.1, 6 G5)
Tier: C · Affects: schema, tests · Supersedes: none

## DL-016 · 22 Nov 2026

Question: With rating visibility "By role", which built-in roles see ratings?
Decision: Owner and Branch Manager (the permission table leaves the cells blank; branch managers already get low-rating alerts, assumption 01-8). Custom roles can switch it on.
Decided by: Assumption (builder, Tier B; flagged to the lead)
Tier: B · Affects: roles, ratings · Supersedes: none

## DL-017 · 22 Nov 2026

Question: How are core records protected beyond row level security?
Decision: Every tenant table has a composite tenant foreign key, so a record can never point at another tenant's record. Toggle lists (branch workspaces, branch managers, staff branches, role permissions) are switched off with a flag, never deleted. Staff phone and email are visible only to the person, the Owner and managers of their branches; everyone else sees names and roles through a staff directory. Names of branches and workspaces, and job number prefixes, are unique within a tenant. Branch in-charge is a branch field with four toggles, not a role (it has no column in section 4.6).
Decided by: Builder convention (Playbook 10, 11; Phase 1 sections 4.2, 4.5)
Tier: C · Affects: schema · Supersedes: none

## DL-018 · 22 Nov 2026

Question: Where is a future WhatsApp Business API key kept (Phase 1 section 11.1)?
Decision: Never in a table. Tenant settings hold the provider, number and the id of a Supabase Vault secret, all empty and hidden until that add-on.
Decided by: Builder convention (Playbook 10.3)
Tier: C · Affects: tenant settings · Supersedes: none

## DL-019 · 22 Nov 2026

Question: How do the database gates run on every pull request?
Decision: A CI job starts a throwaway local Supabase (Postgres 17), applies every migration from zero, runs the seed twice, lints, and runs the pgTAP tests in supabase/tests/database. The Supabase config file is generated inside CI and not kept in git, so nothing in it can reach the live project through the Supabase GitHub link.
Decided by: Builder convention (Playbook 6 G5 to G8)
Tier: B · Affects: CI · Supersedes: none

## DL-020 · 22 Nov 2026

Question: Does each tenant get an organisation ID?
Decision: Yes. Every tenant has an organisation ID of exactly 10 digits (numbers only, never starting with 0). The database draws it at random from a secure source when the tenant is created, so it cannot be guessed from another tenant's ID; it is unique and can never change, by anyone. It is an identifier only: shown to the tenant's Owner and to super admins, readable by nobody else. It is not used at sign-in: login stays by username alone, unique across HomeDesk (Build Brief 3.6, decided).
Decided by: Ibrahim (message, 22 Nov 2026); visibility and "not at sign-in" from the lead, per Build Brief 3.6
Tier: C · Affects: tenants, super admin screens, Owner settings · Supersedes: none

## DL-021 · 22 Nov 2026

Question: How are the security review findings on the core schema (PR 3) closed?
Decision: Only the Owner edits an Owner or a Branch Manager, including their email and phone. A role counts as Owner or Branch Manager level when it is one, is copied from one (at any depth), or carries staff management, settings or "See all branches"; only the Owner can assign such a role (Phase 1 section 4.2: "any role except Owner and Branch Manager"). When anyone else changes a person's email or phone, that person is notified. Only the Owner sets a new staff member's incentive approver; anyone else gets the default (approval needed, no approver). The activity log records the internet address added by the hosting network (cf-connecting-ip, else the last x-forwarded-for entry), never the visitor's own claim. When a request comes through HomeDesk's server, its trusted security-definer functions call app.set_visitor_ip() with the verified visitor address; the address is honoured only with an HMAC signature over the address and the transaction id, keyed by a random secret that only the database owner can read, so set_config by a user or a request header cannot fake it. Email, phone and organisation ID values are never written to the log, only the fact that they changed. Links between records (role permissions, branch workspaces, branch managers, staff branches) cannot be repointed once made, only switched off. The staff directory shows name and role only. Branch creation locks the tenant row, so two parallel requests cannot break the one-level branch rule. The Tier C gate reads approvals from the target branch and runs the target branch's copy of its own script; seed data, CI workflows and check scripts are Tier C areas; the Supabase command-line version is pinned.
Decided by: Builder convention, from the PR 3 security review (Playbook 10)
Tier: C · Affects: staff, roles, activity log, CI · Supersedes: none

## DL-050 · 22 Nov 2026

Question: Do customers belong to a branch or to the whole company?
Decision: To the whole company. There is one customer per mobile number per company (Build Brief 3.6), so a receptionist at any branch finds the existing customer instead of making a duplicate. The same mobile may exist in two companies; they never see each other. A preferred branch is kept as a field, not as a wall. Who sees customers follows "View customers": full sees all; own sees only the customers of their own jobs.
Decided by: Builder convention (Build Brief 3.6; Phase 1 section 4.6)
Tier: C · Affects: customers, search, first entry · Supersedes: none

## DL-051 · 22 Nov 2026

Question: What does "merge customers" do?
Decision: The person picks the record to keep and the duplicate, sees a preview of what moves, and gives a reason. Every record that points at the duplicate (addresses, notes, flags, photos, and any later table that links to a customer, found automatically) moves to the kept record. The duplicate is never deleted: it is marked "merged" with a pointer to the kept record, so an old link or a search by its mobile still lands on the right customer. Repeated flags are closed, the duplicate's default address stops being default, an earlier chain of merges is flattened, and the action is logged. Needs "Merge customers". It cannot be undone from the screen.
Decided by: Builder convention (Phase 1 section 5.2; Playbook 7 Tier C)
Tier: C · Affects: customers and every table that links to a customer · Supersedes: none

## DL-052 · 22 Nov 2026

Question: What customer details may the activity log hold?
Decision: None of the personal ones. Name, mobile, other phone, date of birth, address text, map link, landmark, coordinates, note text and file names are written as [hidden]: the log shows that a field changed, not what it said. A mobile change logs both numbers masked (last four digits only). This keeps the log useful for "who changed what" while anonymising a customer really removes their details.
Decided by: Builder convention (Playbook 10.1; compliance data)
Tier: C · Affects: activity log, customers · Supersedes: none

## DL-053 · 22 Nov 2026

Question: What does "anonymise customer" remove?
Decision: The person types REMOVE and gives a reason; it needs "Anonymise customer". The customer row stays (so jobs and money keep their history) but the name becomes "Removed" plus the company's customer label, and mobile, other phone and date of birth are emptied. Addresses, notes and photo records of that customer and of every record merged into it are erased in place (text emptied, marked erased), and the photo files themselves are deleted from storage. Jobs and money rows are not touched. It cannot be undone.
Decided by: Builder convention (Phase 1 section 5.2; Playbook 7 Tier C)
Tier: C · Affects: customers, addresses, notes, photos, storage · Supersedes: none

## DL-054 · 22 Nov 2026

Question: Who can edit and delete customer notes and photos?
Decision: Anyone who can see the customer adds notes, flags and photos. The author edits a note within 24 hours. The author within 24 hours, or the Owner at any time, deletes a note or photo, with a reason. Deleting is a soft delete (kept for the recycle bin, assumption 01-10). Removing a flag needs "Remove customer flags" and a reason.
Decided by: Builder convention (Phase 1 section 5.2)
Tier: B · Affects: notes, photos, flags · Supersedes: none

## DL-055 · 22 Nov 2026

Question: How does "own customers only" work before jobs exist?
Decision: A database helper lists the customers of the user's own jobs. Until the jobs module replaces it, it returns an empty list, so a user with "View customers: own" sees no customers. That is the safe side; the jobs module fills it in.
Decided by: Builder convention (module order, Playbook 3.1)
Tier: C · Affects: customers, jobs · Supersedes: none

## DL-056 · 22 Nov 2026

Question: How does the customer CSV import work?
Decision: Needs "Import customers". At most 5,000 rows per file. The person maps columns, sees a dry run (new, updated, errors per row) and then imports. Mobiles are cleaned the same way as on screen. A row whose mobile already exists only fills empty fields and adds missing flags; it never overwrites. Bad rows are skipped and can be downloaded as a CSV with the reason. One log entry records the counts.
Decided by: Builder convention (Phase 1 section 5.2)
Tier: C · Affects: customers · Supersedes: none

## DL-057 · 22 Nov 2026

Question: Who maintains the list of customer flags?
Decision: People with "Manage settings", on Customers > Flags. Each flag has a name and a colour tone. Flags are switched off, never deleted.
Decided by: Builder convention
Tier: A · Affects: customer flags · Supersedes: none

## DL-058 · 22 Nov 2026

Question: Where does an address get its map position when no map link is given?
Decision: From a shared table of pin code centres (India), readable by every signed-in user and written only by the server. A map link always wins over the pin code centre; the address records which one was used. The full pin code list is loaded by a script, not by the seed.
Decided by: Builder convention
Tier: B · Affects: addresses, routes · Supersedes: none

## DL-059 · 22 Nov 2026

Question: When does the first-entry form look up a mobile?
Decision: As soon as the number is complete (10 digits after removing spaces, +91 and a leading 0). If the number exists, the form shows that customer with flags and addresses and offers "Use this customer"; it never makes a second record. A number that was merged away finds the kept record.
Decided by: Builder convention (Ibrahim's UX requirement 2)
Tier: B · Affects: first entry, quick create · Supersedes: none

## DL-060 · 22 Nov 2026

Question: How are short Google Maps links (maps.app.goo.gl) read?
Decision: On HomeDesk's server only, by following the redirect from an allow-list of Google hosts, without fetching the page. Any other host is refused. The browser never fetches the link.
Decided by: Builder convention (Playbook 10)
Tier: B · Affects: addresses · Supersedes: none

## DL-061 · 22 Nov 2026

Question: Is the full India pin code list loaded now?
Decision: No, deferred. The seed carries a few demo pin codes; an address whose pin code has no centre simply gets no map position until it has a map link. The loader script (Tier B) is written when routes and maps need it. Short map links (maps.app.goo.gl) are expanded by a server route built in the field and tracking module (T7), once sign-in gives a session; the helper is ready in the customers module.
Decided by: The lead (22 Nov 2026)
Tier: B · Affects: addresses, routes · Supersedes: none

## DL-062 · 22 Nov 2026

Question: How does the menu use the tenant's customer word, and where does the top bar search go?
Decision: The app shell takes label values from the staff layout and fills them into menu labels, so the customers group reads "Patients" for a clinic. Until sign-in supplies tenant settings, the neutral sample word is used. The top bar search box opens /search?q= (at most 100 characters).
Decided by: The lead (22 Nov 2026)
Tier: A · Affects: app shell, search · Supersedes: none
