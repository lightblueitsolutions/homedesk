# Backlog after the repairs

Built only after the 25 Dec 2026 audit repairs are finished ("fix the repair and start build after that only", DL-5309). Last verified: 25 Dec 2026.

## Phase 2 (DL-5304), in this order

1. Reports with PDF and Excel downloads (step 11: report catalogue and custom report), large ones prepared in the background with the empty `export_jobs` table (audit PERF-01).
2. Step 12 is built but for the company download (6 below): bill matching (DL-6000), the morning briefing (DL-6010) and the month-end statement (DL-6020).
3. Recurring orders (step 4).
4. Incentive disputes and overrides, recurring incentive (step 7).
5. Next-step panel (8), win-back list, scorecards and leaderboards (9).
6. Owner download at any time (step 12) and the small gaps below.
7. Phase 2 acceptance run (13).

## Small gaps in finished features (audit FEAT-04)

- Photo upload on the booking link (DL-1451).
- Super admin view-only look at a company (DL-1510).
- A ready message for points about to expire (new message kind).
- Lead list download.
- Settings columns kept but unused until their features exist: `win_back_lapse_days`, `is_win_back_per_workspace`, `recurring_max_months`, `whatsapp_api_*`, `workspaces.is_next_step_compulsory`, scorecard weights.

## Repairs that wait for other work (not new features)

- Date, time and number formats applied on every screen (audit FEAT-01), after the parked pull requests land.
- Speed: Home layout shift 0.101, Customers and Settings full load on mobile data (audit PERF-02).
- Re-run the standard 6.1 check (audit SCOPE-03) after the parked pull requests are cleared.
