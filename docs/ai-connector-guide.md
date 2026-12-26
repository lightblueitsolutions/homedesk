# HomeDesk AI Assistant: guide

Standard: LBIT v6.1 §22 (AI connector for tenant users). Decisions: DL-3900 to DL-3912, and DL-3920 to DL-3925 (one AI setting per role, no company switch). It replaces the November AI connector (DL-1005 to DL-1010), which had its own sign-in pages and its own tokens.

## What it is

Each person can connect an AI app they already use (Claude, ChatGPT or any other app that supports MCP connectors with sign-in) to their own HomeDesk account. The AI then works as that one person: it sees and does only what their role allows in their company, and everything it does is recorded under their name, marked **via AI assistant (app name)**.

Technically the link is an MCP server (Model Context Protocol, Streamable HTTP) at `https://<your HomeDesk address>/connect-ai`. Sign-in goes through the Supabase project's own OAuth 2.1 server (PKCE, dynamic client registration). HomeDesk issues no tokens of its own any more.

## Who can use it: one setting per role, then each person's own switch

| Setting                       | Where                                       | Who can change it | Default                      |
| ----------------------------- | ------------------------------------------- | ----------------- | ---------------------------- |
| AI assistant (MCP), on a role | Role Master, a role, **AI assistant (MCP)** | The Super Admin   | No (Super Admin: always Yes) |
| My AI access, per person      | User menu, **AI Assistant**                 | The person        | Off                          |

There is no company-wide switch and there are no AI permission rows in Role Master: the role setting is the only AI control a company has. To stop AI for the whole company, the Super Admin sets the roles to No (their own role keeps it; they simply leave their own switch Off) and can press Disconnect all in Rule Settings, AI Assistant.

An AI app works only while the person's role has AI assistant (MCP), the person's own switch is On, the company's plan includes AI Assistant, the person is active, and the connection has not been disconnected. Turning the role setting or the person's switch off ends the affected connections at once; turning it back on does not bring them back, people connect again.

**Plan.** AI Assistant is a plan module (on in every plan today). When HomeDesk switches it off for a company's plan, or for one company in the console, the role setting is locked with a short note, no role can be set to Yes, and every AI app of that company is refused.

The AI never changes roles, permissions, staff accounts or any AI setting, never completes or cancels an order, and is never treated as the Owner for Owner-only company rules, whatever the role allows.

## Turning it on (Super Admin)

1. Open **Role Master**, choose each role that should use it, and switch on **Allow AI assistant (MCP)** in its AI assistant (MCP) card. The Super Admin's role has it already and cannot lose it.
2. People on those roles now see **AI Assistant** in their user menu. Each person switches it on for themself.

**Rule Settings, General, AI Assistant** (Super Admin only) lists every connected AI app with Disconnect and Disconnect all, and everyone's AI Activity. It has no switch.

## Connecting an AI app (each person)

1. Open the user menu (top right) and choose **AI Assistant**.
2. Switch on **My AI access**. Your own link and the steps appear only now.
3. Press **Copy the link**.
4. In Claude: Settings, Connectors, **Add custom connector**. Give it a name (for example HomeDesk), paste the link and add it. (ChatGPT: Settings, Connectors (developer mode), Create, then paste the link.)
5. Press Connect and sign in with your HomeDesk login when asked. If your company uses an email code and your sign-in is older than 10 minutes, HomeDesk asks you to sign in again first.
6. The connect page shows who you are signed in as, your company and the AI app's name. Press **Allow**. The page says **Connected** and sends you back to the app.
7. Ask the app something, for example "Which orders are due today?"

Each app you connect is its own card under **Connected AI apps**, with **Disconnect**. **My AI Activity** lists everything done through your connections, newest first. HomeDesk's own platform staff cannot connect.

## What the AI app can do

| Tool              | What it does                                                      |
| ----------------- | ----------------------------------------------------------------- |
| whoami            | Who you are signed in as, your company, role and branches         |
| list_workspaces   | Workspaces, their stages and branches                             |
| list_orders       | Open orders of a workspace, with stages and timers                |
| get_order         | One order in full (customer, address, history)                    |
| find_customers    | Customers by mobile number or name                                |
| list_leads        | Leads you can see                                                 |
| today_board       | A branch's board for today                                        |
| add_customer_note | Adds a dated note to a customer, under your name (the one change) |

Creating first entries and moving stages are not offered yet: those database doors run only with the server key, so they cannot be called as the person (DL-3910). Money, completing, cancelling and deleting stay on the screens.

## AI Activity and the Audit Trail

- Every connection, disconnection, refusal and tool call is an AI Activity row (activity log, record type `ai_connections`).
- Every change the AI makes is also in the **Audit Trail** under the person's name, with **via AI assistant (app name)**.
- Each person sees only their own AI Activity. The Super Admin sees every person's on Rule Settings, General, AI Assistant, and can filter to one user, one role, one AI app or a date range, and download it as CSV.

## When a connection ends

Disconnect (one app or all), the person's own switch, the role setting set to No, a change to a role without it, the company's plan no longer including AI Assistant, the person being disabled, **Sign out everywhere**, a password change or an email change. Each one marks the connection ended with its reason, revokes the Supabase consent and deletes the app's sessions, so the next call is refused.

Limits: 20 connect attempts a minute per person; 60 tool calls a minute per person and 300 per company.

## Setup and deploy order

1. Supabase (already done for this project): Authentication, OAuth Server on, Authorization Path `/connect-ai`, dynamic client registration on. The Site URL must be the HomeDesk address.
2. Apply migration `20261213100000_s22_ai_assistant.sql` before the app deploy. It ends every November connection, sets every company switch Off and removes the old connector functions. The old tables stay until tenant purge.
3. Deploy the app. `NEXT_PUBLIC_SITE_URL` must be the final HomeDesk address, so the copied link and the metadata documents carry it.
4. Old links (`/api/mcp`) now answer 410 with the new link; people connect again.
5. Migration `20261230950300_ai_role_only.sql` (DL-3920 to DL-3925) takes the company switch out of use, removes the two AI permission keys, makes AI Assistant a plan module (on in every plan), and sets each person's own switch Off by default. Nobody gains access: a company whose switch was Off has its roles other than the Super Admin's set back to No, and every person's own switch goes Off except for people with an AI app connected at that moment.

## For the Owner: before using it with real data

The AI provider (for example Anthropic or OpenAI) sees the data the AI reads, so it can answer. Text in HomeDesk (names, notes) is typed by people, and an AI can mistake a note for an instruction. HomeDesk tells the AI that such text is data and limits what it can do, but read what it proposes before you agree.
