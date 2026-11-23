# Tier C review card: payment modes

Draft card from the payment modes thread, for the lead's P1-M2 review pack. Not merged.
Card number is provisional; the lead numbers cards across the milestone.

```
TC-P1M2-04  ·  Payment modes and the cash-like switch
Phase list item: Phase 1, item 9
Area: Money

What changes
Every company gets five built-in ways to be paid: Cash, UPI, Card, Loyalty
Points and Pay Later. Only Cash counts as cash in a staff member's hand.
Loyalty Points and Pay Later are shown but locked off with the note
"Available in a later update"; nobody can switch them on until the phase
that brings them. The Owner can add the company's own modes (for example
Cheque, counted as cash, or Bank transfer, not counted as cash), switch any
mode off and on, and rename their own modes. Everyone else can see the list
(they need it to record a payment) but cannot change it.

What could go wrong
- Pay Later or Loyalty Points gets switched on before it is ready.
- A built-in mode is renamed or deleted and old payments show the wrong name.
- A mode with payments is deleted, so past payments lose their mode.
- Someone flips "cash-like" on a mode that already has payments, which would
  silently change every staff member's cash in hand.
- A staff member who is not the Owner changes the list.
How we guard against it
- A locked mode can never be switched on, and no payment can ever be
  recorded in it. This holds for staff, for HomeDesk's own server code using
  its server key, and for the database's own functions. Only a HomeDesk
  update (the Phase 2 or Phase 3 release you approve) can unlock it.
- A payment in a mode that is switched off is refused too.
- Built-in modes can never be deleted, and their names and cash-like
  setting never change.
- Once any payment uses a mode, the database marks it as used. A used mode
  can never be deleted, and its cash-like setting never changes. It can still
  be switched off, so it is not offered for new payments.
- A company's own mode that was never used can be deleted, but only with a
  reason, which goes into the activity log. The database refuses any delete
  without a reason, even from server code.
- Only staff with "Manage settings" (the Owner by default) can change modes;
  this is checked on the server and again by the database. Each company sees
  only its own modes.
- Every add, change and delete is in the activity log with who did it.

Tested
84 automatic database tests for payment modes pass (built-ins for every new
company, locks, fixed names, used modes, permission per role, reasons,
activity log, and every lock tried again with the server key). With sign-in
and settings included, all 1,469 database tests pass. 25 automatic screen,
server and database-connection tests pass. Screen checked for sideways
scrolling at 30 widths from 360 to 2560, accessibility at 390 and 1280, and
no tick-boxes. An independent review found one hole (server code could unlock
Pay Later); it is fixed and tested.

Can it be undone?
Yes, with effort: the screen and rules can change in a later update; modes
that have payments stay forever by design.

Recommendation
Approve, once the reviewer finds no open issue. Matches Phase 1 section 5.5,
acceptance lines 5 and 6 of section 5.8, and assumption 17. One rule goes
beyond the documents for safety: the cash-like setting is fixed once a mode
has payments (see decision notes below).

Try it
Preview link of the milestone branch. Sign in as demo.owner, open
/settings/payment-modes. Pay Later's switch cannot be turned on; add
"Cheque" with cash-like on; switch UPI off and on. Sign in as demo.cashier:
the same list shows, read-only.
```

## Decision log entries for the lead to add (numbers assigned by the lead)

1. Payment modes: built-in names (Cash, UPI, Card, Loyalty Points, Pay Later) and their cash-like setting are fixed. Screens show built-in names from the language file by their fixed key, so a later translation does not touch the data. Decided by: coordinator brief (from Phase 1 section 5.5). Tier C.
2. A payment mode that has been used on any payment keeps its cash-like setting for ever; to change it, switch the mode off and add a new one. Reason: changing it would rewrite every cash-in-hand figure that used it, which edits money after the fact (project rule 8.8). Decided by: builder, for Ibrahim's review in the card above. Tier C.
3. A company's own payment mode that was never used can be deleted, with a reason saved in the activity log (Phase 1 section 5.5 forbids deleting only used modes; Playbook 12.3 item 6 asks for a reason). Built-in and used modes can never be deleted. Decided by: document. Tier C.
4. Loyalty Points and Pay Later are stored as locked. Only a later-phase migration unlocks them; neither users, the server key nor database functions can (review P7-B1) (Phase 2 for Pay Later, Phase 3 for Loyalty Points). Decided by: assumption 17, built as assumed. Tier B.
5. A payment mode name is 1 to 40 characters, unique within the company ignoring capitals and extra spaces. Decided by: builder convention. Tier B.
6. Every staff member of the company can read the payment modes (needed to record a payment); only "Manage settings" changes them; a super admin can manage them like the Owner, as for workspaces. Decided by: document (Phase 1 section 4.6) and builder convention (super admin). Tier C.

## Assumptions checklist

- Document 01, number 17 (Loyalty Points and Pay Later locked off until their phases): built, on branch `claude/project-thread-bv5ald`, tested by `supabase/tests/database/70_payment_modes.test.sql`.

## Rule for the money module (payments, T8)

Every table that records a payment mode (any uuid column whose name contains `payment_mode`) must have:

- a foreign key `(tenant_id, payment_mode_id) references payment_modes (tenant_id, id) on delete restrict`, with an index; and
- `create trigger <table>_payment_mode_used after insert on public.<table> for each row execute function app.tg_payment_mode_used('payment_mode_id');`

`70_payment_modes.test.sql` fails if such a column lacks either, including a column with no foreign key at all, or a trigger naming the wrong column. The trigger also refuses a payment in a locked or switched-off mode, so the payments module gets that rule for free. Only cash-like modes enter cash handover (`is_cash_like`). Locking and unlocking is done only by a migration (`app.is_migration()`); a later phase's unlock migration needs its own Tier C card.
