# HomeDesk Driver (Android app)

One codebase: the app is a thin Android shell (Capacitor 9) around the live HomeDesk web app. It opens
`https://homedesk-gray.vercel.app/field` (change with `HOMEDESK_APP_URL` at build time), signs in with
the normal HomeDesk sign-in and uses the same Supabase database. Decisions: DL-4200 to DL-4211.

What the shell adds, because a browser cannot do it:

| Need                                                                        | Where                                                                                         |
| --------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------- |
| Location every 30 s while a job is In progress, screen locked or app closed | `android/.../TrackingService.java` (foreground service, "HomeDesk: tracking on" notification) |
| Points kept on the phone without signal, sent on reconnect                  | `PointStore.java` (private SQLite), `Uploader.java`                                           |
| Permission explainer before Android's prompt                                | `/field/location-permission` (web), `TrackerPlugin.java`                                      |
| Only the driver screens                                                     | `src/proxy.ts` + `isDriverAppPath` in `src/modules/driver-app/model.ts`                       |

Flow: driver presses Start job → the job page asks `POST /api/driver-app/pass` → the database gives a
signed upload pass only to the job's tracked person → the page starts the phone's tracker with it →
the tracker records a point every 30 s into the phone's store and sends batches to
`POST /api/driver-app/points` → the database checks the pass, session, person and job each time, keeps
the trail (when history is allowed) and moves the job's live point → when the job ends the server answers
`jobOpen: false` and the tracker stops; Sign out stops it at once and deletes unsent points.

Files: `capacitor.config.ts`, `android/`, `driver-app/www/` (the "No connection" page),
`src/modules/driver-app/`, `src/app/api/driver-app/`, `supabase/migrations/20261213900000_driver_app_location.sql`.

Building: see [signing.md](signing.md). Google Play forms: [play-console.md](play-console.md). Phone
checks: [phone-test-checklist.md](phone-test-checklist.md).

Known limits

- Not yet run on a real Android phone (see the checklist).
- Some phone makers (Xiaomi, Oppo, Vivo, Samsung power saving) stop background apps harder than Android
  itself. Drivers may need to set HomeDesk Driver's battery use to "Unrestricted".
- After the phone restarts, tracking resumes only when the driver opens the app again.
- The upload pass lasts at most 14 hours; a job longer than 12 hours stops recording, as in the browser.
