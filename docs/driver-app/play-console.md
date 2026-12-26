# Google Play Console answers (HomeDesk Driver)

Copy these into Play Console. Re-check them if the app changes. Privacy policy URL:
`https://homedesk-gray.vercel.app/privacy` (use your own domain once HomeDesk has one; the page is
the shared HomeDesk privacy notice, with a section on the driver app's location. Google Play
expects the policy to name a privacy contact: it is still "to be added in the final version" on
that page, so the lawyer-checked version must be live before you submit).

## App content > Data safety

**Data collection and security**

- Does your app collect or share any of the required user data types? **Yes**
- Is all of the user data collected by your app encrypted in transit? **Yes**
- Which of the following methods of account creation does your app support? **None of the above / the
  app does not let people create accounts**: accounts are created by the employer in HomeDesk. Add the
  note: "Accounts are created and deleted by the user's employer. Users ask their employer, or write to
  the contact in the privacy policy, to delete their account and data."
- Data deletion: **Yes, users can request that their data be deleted** (through their employer or the
  privacy policy contact). Location data is deleted automatically after 30 days.

**Data types** (for each: collected, not processed ephemerally, purpose)

| Data type                                   | Collected                                                   | Shared                                                                                                          | Required or optional                                                        | Purposes                                                      |
| ------------------------------------------- | ----------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------- | --------------------------------------------------------------------------- | ------------------------------------------------------------- |
| Location > Precise location                 | Yes                                                         | **Yes**: the job's customer sees the driver's live position on their tracking link while the job is in progress | Optional (the driver can refuse the permission; jobs still work, untracked) | App functionality                                             |
| Location > Approximate location             | Yes                                                         | Yes (same as above)                                                                                             | Optional                                                                    | App functionality                                             |
| Personal info > Name                        | Yes                                                         | No                                                                                                              | Required                                                                    | App functionality, Account management                         |
| Personal info > Email address               | Yes                                                         | No                                                                                                              | Required                                                                    | Account management                                            |
| Personal info > Phone number                | Yes                                                         | No                                                                                                              | Optional                                                                    | App functionality, Account management                         |
| Personal info > User IDs                    | Yes                                                         | No                                                                                                              | Required                                                                    | Account management, Fraud prevention, security and compliance |
| Photos and videos > Photos                  | Yes (job and delivery photos the driver adds)               | No                                                                                                              | Optional                                                                    | App functionality                                             |
| App activity > App interactions             | Yes (HomeDesk's activity log of actions)                    | No                                                                                                              | Required                                                                    | Fraud prevention, security and compliance                     |
| App activity > Other user-generated content | Yes (customer names, addresses and notes the driver enters) | No                                                                                                              | Required                                                                    | App functionality                                             |
| App info and performance > Crash logs       | Yes (Sentry, personal details removed)                      | No                                                                                                              | Required                                                                    | App functionality                                             |
| App info and performance > Diagnostics      | Yes (Sentry)                                                | No                                                                                                              | Required                                                                    | App functionality                                             |

Service providers that host HomeDesk (Supabase, Vercel, Sentry) do not count as "sharing" in Play's form.

## App content > Sensitive permissions > Location permissions (background location declaration)

**Which feature in your app uses location in the background?** (one sentence)

> Live tracking of a delivery or home-service job: while a driver's job is in progress, HomeDesk Driver
> shares the driver's location every 30 seconds with their company's dispatch screen and with the
> customer's tracking link, including when the screen is locked or the app is not in use.

**Why does this feature need background location?**

> Drivers lock the phone or use navigation apps while driving to the customer. The customer's live
> tracking link and the company's dispatch map would stop updating the moment the driver leaves the
> HomeDesk screen. Tracking runs only between "Start job" and the job's completion or cancellation (or
> sign-out), always with an ongoing "HomeDesk: tracking on" notification, and never when the driver is
> not on a job.

**Prominent disclosure** (already in the app, shown before Android's prompt):

> HomeDesk Driver collects your location to track your jobs in progress for your company and for the
> customer's tracking link, even when the app is closed or not in use.

**Video** (Play asks for a link, for example an unlisted YouTube video, up to 30 seconds): record the phone
screen showing (1) signing in, (2) the "Location for your jobs" screen with the disclosure, (3) Android's
prompt and choosing "Allow all the time", (4) pressing Start job and the "HomeDesk: tracking on"
notification, (5) locking the phone, and (6) the moving point on the dispatch map or the customer link.

**Foreground service declaration** (App content > Foreground service permissions): type **Location**.
Description: "Records the driver's location every 30 seconds while a job is in progress and shows an
ongoing notification; stops when the job ends or the driver signs out." Use the same video.

## Store listing (draft)

- App name: HomeDesk Driver
- Short description: Your HomeDesk jobs on the road, with live job tracking for your company.
- Category: Business. Contains ads: No. Target audience: 18 and over.

## Honest risk

Google sometimes refuses background location for apps whose main purpose is an employer tracking its
staff, and suggests foreground-only or a private (Managed Google Play) app. The declaration above leads
with the customer-facing delivery tracking, which Google lists as an accepted use. If Google still
refuses, the fallback is publishing HomeDesk Driver as a private app for client companies through
Managed Google Play (no review of this kind, but each client's phones must be managed).
