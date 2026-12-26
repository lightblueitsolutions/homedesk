# P22-M4 Tier C review card: early presses that would act by themselves

Decision: DL-5936. No database change.
Tests: src/core/ui/early-input.test.tsx, src/core/ui/acts-at-once.test.ts.

```
TC-P22M4-24  ·  A press that acts with no question is not kept
Area: Screens (sign-in, money and order pages among them)

What changes
A press made in the first moment of a page, before it is ready, is kept
and given a moment later. That no longer goes for a button or switch that
removes, cancels, pays, or ends someone's access or sign-in protection
with no question in between. There the press does nothing, and the person
presses again. Who may do what, and what each button does, stays the same.

What could go wrong
- A person presses too early, sees nothing happen, and has to press again.
- A button of this kind is missed and still keeps its press.
How we guard against it
- This is how every button worked until 26 December 2026.
- Two reviewers who did not build it went through every button and switch
  of the product, and a test names each one that is marked.
```
