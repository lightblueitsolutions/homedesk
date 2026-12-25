# Tier C review card: features that are not built yet are hidden (P17-M1)

From the full audit of 25 Dec 2026. Decision DL-5320. No business record is changed or removed.

```
TC-P17M1-02  ·  Features that are not built yet are hidden
Area: plan pages, role screen, order upload rules, text-message
settings (DL-5320, DL-5325, no migration)

What changes
Recurring orders and three permissions that do nothing yet no longer
show on plans, roles and settings. Text-message options say they are
not set up yet.

What could go wrong
- A feature is built later and stays hidden.
How we guard against it
- One list in the code names what is hidden; the builder takes the
  name off when the feature is built. Nobody's rights change.

Can it be undone?
Yes, by reverting the change.

Recommendation
Approve.
```
