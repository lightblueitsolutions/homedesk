# P11-M28 Tier C review cards: one AI setting per role

Decisions: DL-3920 to DL-3925, DL-5258. Migration: 20261230950300_ai_role_only.sql.
Tests: 99_ai_assistant.test.sql (105).

```
TC-P11M28-01  ·  One AI setting per role, no company switch
Area: AI assistant, sign-in of AI apps

What changes
Today two switches must be on before anybody can connect an AI app such
as Claude: one for the whole company and one on the person's role. The
company switch goes. What stays is one setting on each role, "AI
assistant (MCP)": No for every role, always Yes for the Super Admin's.
Each person also has their own switch, which now starts Off. Their link
for the AI app appears only after they switch it on.
HomeDesk can take AI Assistant away from a plan or from one company;
connected AI apps are then disconnected at once.

Existing data
Every person's own AI switch goes to Off, except for somebody with an AI
app connected at that moment. In a company whose switch was off, every
role except the Super Admin's goes to No. Nobody gains access.

What could go wrong
- Somebody keeps or gets AI access they should not have.
How we guard against it
- The database checks plan, role, person and account at every request of
  an AI app, and ends the connections at once when one of them says no.
- The tests connect an AI app and then take away each of these in turn:
  it stops at once, and does not come back by itself.
```

```
TC-P11M28-02  ·  The AI settings screen is the Super Admin's alone
Area: permissions

What changes
The two rows "View" and "Manage AI Assistant" leave the permission list
of a role. The screen that lists every connected AI app, disconnects them
and shows everybody's AI activity is for the Super Admin only.

What could go wrong
- Somebody who was given one of the two rows no longer sees the screen.
How we guard against it
- Everybody still sees and disconnects their own AI apps, in their own
  menu. The Super Admin can do it for everybody.
```
