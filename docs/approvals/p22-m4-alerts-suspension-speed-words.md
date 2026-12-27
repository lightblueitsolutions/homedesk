# Approvals: money overview figure, staff alert emails, suspended company, lighter pages and company words (P22-M4)

Ibrahim approved the first three on the decision card "Approve the new order-page tools, staff alerts and desk rules?" with "Approve all of these" (decision card cmsg_018iPxArNKZrka8CPzWioQG1ABjLQhvQsQQZrbvxYUvbvL, 26 Dec 2026). The card names them as "the money overview no longer counts these orders twice", "Staff alerts: you choose which also go by email. All start off." and "Suspended company: its people see one page saying why, instead of being signed out." He did not review the code; tests and an independent review do that before each merge, as the card says.

TC-P22M4-09 · Approved · 26 Dec 2026 · decision card, Pay Later: the two pictures of the money overview count an order on Pay Later once
TC-P22M4-10 · Approved · 26 Dec 2026 · decision card, Staff alerts: a company chooses which alerts also go by email, all off at the start
TC-P9M613-05 · Approved · 26 Dec 2026 · decision card, Suspended company: one page that says why, instead of being signed out

Ibrahim approved the next three on the decision card "Approve three small repairs to cash, driver pay and sign-in?" with "Approve all three" (decision card cmsg_018iPxArNKZrka8CPzWioQG1N1iz4C1XEkHqk5vqtXdhdR, 26 Dec 2026). The card says that no stored amount changes and that driver pay already approved stays as it is.

TC-P22M4-12 · Approved · 26 Dec 2026 · decision card, Driver pay by distance: measured from the location's exact place when it has a short map link, from the next time the location is saved
TC-P22M4-13 · Approved · 26 Dec 2026 · decision card, Cash in hand: with one location picked, a person's cash shows only where they last took cash
TC-P22M4-14 · Approved · 26 Dec 2026 · decision card, Mobile number for sign-in: the staff page refuses a number that already signs somebody in elsewhere

No card was pressed for the last six. They are recorded under Ibrahim's standing rule of 26 December 2026: "you may merge to production yourself once every check passes. Stop and ask me only for spending money, deleting real data, or anything that would affect a real client's data." (message cmsg_018iPxArNKZrka8CPzWioQG1QNrCMYLnnVsjYc52XBF5H1). They do not touch money, sign-in, permissions or privacy: the first changes how fonts load and adds a check on page weight, the second moves the company's words to one settings page that only the Super Admin can save, as before, the third and fourth let a company write its own words for the alerts its staff already get, and the fifth adds locks behind the screens on tables nobody signed in can reach, so nobody gets or loses a right. The sixth repairs a test only.

TC-P10M13-03 · Approved · 26 Dec 2026 · standing rule: lighter pages and a page-weight check
TC-P9M613-02 · Approved · 26 Dec 2026 · standing rule: the company's words on one settings page
TC-P10M11-02 · Approved · 26 Dec 2026 · standing rule: the company's own words for each staff alert
TC-P10M11-04 · Approved · 26 Dec 2026 · standing rule: the bell and push show the company's words
TC-P22M4-15 · Approved · 26 Dec 2026 · standing rule: row rules on six internal tables, and scripts from HomeDesk's own address only
TC-P22M4-16 · Approved · 26 Dec 2026 · standing rule: a sessions test counts only its own made-up sessions, so it can no longer fail by chance

No card was pressed for the next one either. It is recorded under the same standing rule (message cmsg_018iPxArNKZrka8CPzWioQG1QNrCMYLnnVsjYc52XBF5H1). It changes only the order in which the automatic checks start their throwaway database. No test is changed or skipped, and no product file changes.

TC-P22M4-18 · Approved · 26 Dec 2026 · standing rule: the checks start their test database empty, with its scheduler resting, on ports kept free for it

No card was pressed for the next two either. They are recorded under the same standing rule (message cmsg_018iPxArNKZrka8CPzWioQG1QNrCMYLnnVsjYc52XBF5H1). They do not touch money, sign-in, permissions or privacy, and no stored row changes. The first lets a location ID be up to 15 characters, which only the Super Admin can type, as before, and takes away the button that gave every location a new ID. The second repairs three tests only.

TC-P9M613-04 · Approved · 26 Dec 2026 · standing rule: a location ID is 1 to 15 capital letters, digits, hyphens and dots; filling empty contact emails of older locations is not part of it
TC-P22M4-20 · Approved · 26 Dec 2026 · standing rule: three tests no longer fail around midnight

No card was pressed for the next one either. It is recorded under the same standing rule (message cmsg_018iPxArNKZrka8CPzWioQG1QNrCMYLnnVsjYc52XBF5H1). It changes only how the automatic checks are started: the same tests run in parts at the same time, and a count proves that none is left out. No test is changed or skipped, and no product file changes.

TC-P22M4-26 · Approved · 27 Dec 2026 · standing rule: the long checks run in parts side by side, and every part must have run and passed
