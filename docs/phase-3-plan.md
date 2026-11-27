# Phase 3 build plan: Loyalty, Offers and the Rest

Source: Phase 3 document (03, version 1.0) section 2 build order, Builder Playbook section 3.3 (milestones P3-M1 to P3-M5), Build Brief. Written 23 Nov 2026 by the Phase 3 step 1 thread. Ids: Tier C cards from TC-P3M1-01, decisions DL-900 to DL-999 (this thread used DL-900 to DL-939). Migrations from 20261128000000.

## 1. Milestones and steps

Step numbers are the Phase 3 document's build order. As in Phase 2 (DL-200), step 1 creates every Phase 3 table, so no two step threads alter the same table at once (DL-900). A step owns the logic (actions, nightly runs, screens) over its tables. A step that needs a column step 1 did not foresee adds it in its own migration, in its own tables only, and says so in its report.

| Milestone             | Step | What                                                                     | Depends on | Owns (logic over these tables)                                                                           | Tier C             |
| --------------------- | ---- | ------------------------------------------------------------------------ | ---------- | -------------------------------------------------------------------------------------------------------- | ------------------ |
| P3-M1 Schema and SMS  | 1    | Schema, permission keys, read rules, database rules, separation tests    | Phase 2    | Every Phase 3 table (structure only)                                                                     | Yes (list item 1)  |
| P3-M1                 | 2    | SMS gateway, registered texts, credit ledger, super admin top-up         | 1          | sms_templates, sms_settings, sms_log, sms_credit_entries, sms_otps                                       | Yes (list item 2)  |
| P3-M2 Loyalty core    | 3    | Points: earn, batches, expiry, OTP redeem, reversal, advance points      | 2          | loyalty_settings, point_entries                                                                          | Yes (list item 3)  |
| P3-M2                 | 4    | Vouchers, coupons, flash sales, VIP                                      | 3          | vouchers, voucher_codes, voucher_uses, vip_settings                                                      | Yes (list item 4)  |
| P3-M2                 | 5    | Membership packages, prepaid balance, wallet page                        | 3          | membership_packages, customer_memberships, membership_entries; prepaid bucket of wallet_entries          | Yes (list item 5)  |
| P3-M3 Rewards         | 6    | Referrals and promoter pay                                               | 3          | promoters, referrals (referral settings live on loyalty_settings)                                        | Yes (list item 6)  |
| P3-M3                 | 7    | Free delivery, urgent surcharge, late-delivery compensation              | 3          | free_delivery_entitlements, compensation_settings, compensations                                         | Yes (list item 7)  |
| P3-M3                 | 8    | Campaign results report, reports 17, 18, 28                              | 3 to 7     | report reads only                                                                                        | No                 |
| P3-M4 Customer-facing | 9    | Booking link, Appointments add-on, repeat booking                        | 2          | booking_links, booking_requests, appointment_settings, appointment_slots                                 | Yes (list item 8)  |
| P3-M4                 | 10   | Complaints, redo visits, escalation                                      | 1          | complaints, complaint_updates, escalation_settings, choice_lists (complaint categories)                  | Yes (money rules)  |
| P3-M4                 | 11   | Pincode serviceability, route batching, photo checklist, technician card | 1          | branch_pincodes, photo_checklist_items                                                                   | No                 |
| P3-M4                 | 12   | Staff documents                                                          | 1          | staff_documents, document_views, choice_lists (document types)                                           | Yes (list item 9)  |
| P3-M4                 | 13   | Announcements                                                            | 1          | announcements, announcement_reads                                                                        | No                 |
| P3-M4                 | 14   | SMS options: cancel OTP, mobile change OTP, SMS rating link              | 2          | sms_settings switches; uses app.sms_otp_start, public.sms_otp_verify, app.sms_otp_consume, app.sms_queue | Yes (list item 10) |
| P3-M5 Hard parts      | 15   | Offline mode (web only, narrow)                                          | All above  | offline_conflicts                                                                                        | Yes (list item 11) |
| P3-M5                 | 16   | Retention clean-up                                                       | All above  | retention_settings                                                                                       | Yes (list item 12) |
| P3-M5                 | 17   | Acceptance run and Tier C sign-off pack                                  | All        | none                                                                                                     | Yes                |

## 2. Waves (threads in parallel)

| Wave | Threads                                   | Starts when      | Notes                                                                                              |
| ---- | ----------------------------------------- | ---------------- | -------------------------------------------------------------------------------------------------- |
| 1    | Steps 1 and 2 (this pull request)         | now              | One pull request: step 2's tests need step 1's tables                                              |
| 2    | Step 3 (Opus); steps 10, 11, 13 (Sonnet)  | This PR merged   | 10, 11, 13 touch no money                                                                          |
| 3    | Steps 4 and 5 (Opus), one after the other | Step 3 merged    | Both change what a bill may take off (points, vouchers, prepaid), so they run in order like DL-215 |
| 4    | Steps 6 and 7 (Opus); steps 9, 12, 14     | Step 5 merged    | 9, 12 and 14 can start in wave 2 if threads are free: they need only step 2                        |
| 5    | Step 8 (Sonnet), then 15, 16, 17 (Opus)   | Everything above | Sequential                                                                                         |

Every Tier C step gets an independent Opus review before merge.

## 3. Notes for the step threads

- SMS from any step: call `app.sms_queue` (or `app.sms_otp_start` for a code) inside the step's own database door, then pass what it returns to `deliverAndStrip` on the server (`src/modules/sms/server/deliver.ts`). It sends the SMS and hands back the door's answer WITHOUT the number, the text and the DLT id: only that copy may go to a screen, because the text holds the code (DL-976). Never send an SMS from a browser. A repeated request key returns the first message and sends nothing again. At zero credits the queue refuses with `sms_no_credits`: each feature falls back as its section says (step 3: branch manager approval instead of the customer's code).
- Staff screens learn only whether SMS can be sent, never the numbers (DL-925). Use `smsAvailable` (`src/modules/sms/server/status.ts`), not `public.sms_status()` alone: it also says no while the gateway keys are not set, so steps 3, 9 and 14 fall back (points: branch manager approval) instead of waiting for a code that never comes (DL-976).
- Using a one-time code is two calls (DL-973). First the server calls `public.sms_otp_verify` ON ITS OWN, before the step's door, so the try is committed whatever happens next; it answers ok, wrong, expired, too_many_tries, used or not_found and never raises. Only on ok does the server call the step's door, which calls `app.sms_otp_consume` with the same customer or job: it accepts only a verified, unused code for that customer or job and may refuse freely. Checking and using in one transaction is refused (`otp_verify_separately`). Show the verify answer to the person; do not call the door after a non-ok answer.
- Mobile numbers take the company's own country code (`tenant_settings.phone_country_code`). The gateway serves India only: a company elsewhere cannot send SMS (`sms_country_unsupported`) and `sms_status` says no (DL-974).
- A message whose gateway answer never arrives is marked failed (`no_answer`) after 15 minutes and its credits come back (`app.sms_sweep_stuck`, every 10 minutes, DL-975).
- The prepaid balance (step 5) is a new bucket of the Phase 2 `wallet_entries`, not a new table (DL-905). Step 5 adds the bucket value in its own migration.
- The urgent surcharge amount lives on `compensation_settings` per workspace (DL-906).
- Step 7 (DL-1420 to DL-1439): `app.money_bill_totals` now adds the urgent surcharge (`app.offers_bill_surcharge`); any later redefinition must keep that line. Voucher compensations are recorded only: step 4 should issue codes for `compensations` with kind voucher and status given. Points compensations insert a `point_entries` batch under the points lock key of step 3 (PR 65). PR 73 adds the `urgent_surcharges` points give-back trigger; it runs whenever PR 65's `app.points_give_back_over` exists, so the two can merge in either order (DL-1438).
- Settings screens: PR 48 (settings redesign) had not landed when this was written. The Owner's SMS page is at Settings, SMS credits (`/settings/sms`) in the current menu; move it when PR 48 lands.
- PR 51 (payment timing) redefines `public.money_action` and the built-in payment modes. Steps 3 to 7 change the money door too: rebase on it first.
