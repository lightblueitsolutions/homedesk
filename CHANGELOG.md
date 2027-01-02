# Change log

## Route batches know the day, and the calendar keeps its bookings (2 Jan 2027)

- A route batch says when an order is for a later day, and keeps it apart from those that go now. An order whose cancellation waits for an answer is not offered (DL-5950).
- The Appointments calendar keeps a booking when its day becomes a holiday or the opening hours get shorter, marked "Outside the opening hours" (DL-5951).
- New entry and Quick Entry: the "already open" warning goes away with the number, place or work it was about, and saving asks again; the question about an address outside the area does the same. When the location link or the reason for going outside the area could not be kept, the order page says so. A note with an approval or a rejection takes 300 letters, as many as the order keeps (DL-5952).

## On hold keeps the order's place (2 Jan 2027)

- An order on hold goes back to the stage it was held at, with one button ("Back to Ready"), wherever the company has put On hold in its list. The stages on the order page show how far it really was. The person on the road can go on with a held order from the phone (DL-5948).
- An order kept for later stops counting as kept for later when it goes on. It then counts for that day, unless a later day was agreed, so the alerts for late orders and the nightly close include it again (DL-5949).

## The open rules of standard 8.1 (27 Dec 2026)

- Settings has the page Holidays: the days on which the whole company is closed, once or every year, typed, copied from last year or read from a file (DL-5868).
- A location has a short name for tight places such as the top bar (DL-5864).
- The company profile has the start month of the financial year, and the reports have the period "This financial year" (DL-5865). It also shows who the Super Admins are (DL-5866), and has a switch for the set-up steps (DL-5867).
- Reports and their files name the time zone (DL-5862).
- Backup codes for two-step sign-in can be copied and downloaded, and stay on the page until you say that you saved them (DL-5869).
- A Super Admin can give a role the right to reset a person's two-step sign-in. Before a reset HomeDesk asks whether you recognised the person, and the reset disconnects their AI apps too (DL-5870).
- Three notices about the safety of a person's own account always go by email too; a used backup code tells its owner, and failed second steps are in the Audit Trail (DL-5871).
- Making two-step sign-in of a role weaker asks for your own second step once more (DL-5872).
- The staff list shows who has set up two-step sign-in, with a filter, and the role page counts them (DL-5873).
- Lists read only the columns that they show (DL-5863), four indexes were added and two double ones taken out (DL-5861), and the old form of three report functions is gone (DL-5860).

## Every night's backup is loaded once (2 Jan 2027)

- After each good nightly backup the copy is opened and really loaded into a temporary place, every table is counted and every link followed. A copy that cannot be loaded is reported the same night (DL-5269). Nothing changes on the screens.

## A job done without a connection stays done (27 Dec 2026)

## Every page under 200 KB of code (2 Jan 2027)

- No page brings more than 200 KB of code at first; the order page came down from 318 KB, a new order from 275. What is needed later comes by itself right after the page, and the automatic checks stop a page that grows past the limit. A number of a country that no company can choose is shown in groups of three (DL-6240).

## Photos, links and lists say what is true (27 Dec 2026)

- An order started and completed on a phone without a connection is completed once the phone is back, also when both happened before anything was sent. Before, the completion waited in the review list and the order stayed open (DL-5262).
- When the desk and the phone both wrote a proof note, the later one stays and the other one is on the review list, also when the note came with the completion (DL-5262).
- A phone of a read-only (overdue) company keeps its starts, payments and photos and sends them when the company can save again. The field screens say "read-only" and no longer "check your connection" (DL-5264).

## The three largest screen files are split (27 Dec 2026)

- The payment panel, the order page and the new entry form are divided into smaller files (DL-5947). Parts moved, nothing else changed: the screens look and work as before.

## The server key opens no table (27 Dec 2026)

- HomeDesk's own server key can no longer read or write a table directly, today's or a later one. It works through database functions only (DL-5945). Nothing changes on the screens. That the server uses its key while people work stays, as Ibrahim's written exception to standard 8.1 (DL-5946, docs/pre-pilot-checklist.md).

## Two-step sign-in starts on a date (27 Dec 2026)

- When a role starts to require two-step sign-in, the Super Admin chooses when: now, or in up to 14 days. Until then people work on and see a banner with the date. After it, an open screen asks for the second check once and goes on; nobody is signed out or locked out (DL-5943).
- The Super Admin role always has it when another role does, so a Super Admin sets up their own first.

## The two IDs that support asks for (27 Dec 2026)

- My profile shows the Organisation ID and the User ID, each with a button to copy it. The staff page has the button too (DL-5942).

## A Super Admin's email stays (27 Dec 2026)

- Nobody in the company changes a Super Admin's email in the app. A new email is a new person and "Make Owner", confirmed by both. When the old email is gone, the Product Admin moves it in the console on a support request, with a reason that the company can read (DL-5941).

## A click on the menu answers at once (27 Dec 2026)

- The row you click in the left menu is lit at once, also on a slow phone line, before the page is there. Before, nothing changed for about 0.2 seconds (DL-5753).

## Pages ask the database less often (27 Dec 2026)

- Home needs 7 trips to the database instead of 37, and every other office page about 10 fewer than before: the menu, the top bar and Home's panels each come in one answer (DL-5752). Everyone sees the same numbers and rows as before.

## Photos, links and lists say what is true (27 Dec 2026)

- A photo of more than 5 MB no longer stops an order: the phone makes it smaller before it is sent (DL-6230).
- Pages that could not be read say so. A customer's link is not called wrong, Today never shows one location under another's name, and cash in hand is never shown as 0 because the connection dropped (DL-6231, DL-6232, DL-6235).
- Booking: sent twice, the customer is told which booking counts, and a filled form is kept when the session ends (DL-6233).
- On the phone: a photo that cannot be opened says so, sign out without a connection says that you are still signed in, a customer without a number is named as that, the tracking link can be copied, and My earnings is one press from Cash in hand (DL-6236 to DL-6239).
- Words of one trade are gone from all texts (DL-6234).

## Pages load less code (27 Dec 2026)

- A page loads only the words it uses instead of the whole language file (DL-5750), and what is needed later comes later: the rules for phone numbers of all countries, the wording of notifications, the Quick Entry window (DL-5751). Home loads 212 KB of code instead of 351, the new order page 275 instead of 371.
- An address shared from the customer's phone or placed on the map by hand says so, and an order from the booking link says "Booking link": all three showed a code before (DL-5754).

## Money pages say when they could not be read (27 Dec 2026)

- Cash in hand on the phone says that it could not be opened when no answer came, instead of showing an amount of zero. The settings for referrals, automatic VIP and the day-end alert do the same, so standard values are never saved over the company's own (DL-6432).
- Incentive calculator: the figures always belong to the average sale in the box, also when it is changed quickly (DL-6431).

## Home stays quick as a company grows (27 Dec 2026)

- The cash tile on Home, the cash page and the morning briefing look up what they need instead of going through every payment and every cancelled order of the company. With 100,000 orders Home is ready on the server in under 0.2 seconds, before 0.28 (DL-5748, DL-5749).

## Customers, Settings and Home open faster (27 Dec 2026)

- Customers: the first page of the list comes with the page instead of being asked for afterwards. On a slow phone line it is there after about 1.1 seconds instead of 3.3 (DL-5744).
- Settings: opened by its address it goes straight to the first screen, after about 1.2 seconds instead of 2.7 on a slow line (DL-5745).
- Home: the boards, the announcements and the morning briefing are read beside the Today figures, not after them (DL-5746).

## The top bar stands still while the page starts (27 Dec 2026)

- A press on a button in the top bar, such as Quick Entry, right after a page opens is no longer lost: the clock keeps its place from the first moment (DL-5747).

## The long checks run side by side (27 Dec 2026)

- The database tests run in three parts and the browser tests in two, at the same time. "All gates" counts afterwards that every test file ran, each once (DL-5263).

## After a second look (27 Dec 2026)

- Incentive calculator: for a plan that pays on sales, the month's sales amount stands beside the slider and moves with it (DL-6426).
- Customers with a "do not contact" flag are left out of the points reminder, and are not offered a WhatsApp message about a voucher (DL-6428).
- Full company download: photos that were removed, and words typed about a customer whose details are removed, stay out in every list (DL-6429).
- HomeDesk's own page of a company shows no customers and no orders (DL-6427).

## When the connection drops, and pages that are not there (27 Dec 2026)

- A save or a list that gets no answer leaves the page as it was, says so, and can be tried again without saving twice (DL-6225).
- A wrong address shows a HomeDesk page with a way back (DL-6224).
- Who may look at a Settings screen and not change it sees the values without the buttons that change them (DL-6226).
- Somebody added just after midnight without a joining date joined that day, not the day before (DL-6227).
- The activity log names a permission in words, as the role page does.

## Final checks of Phases 1 to 4 (26 Dec 2026)

- Every page and every button is tried as every role; the browser checks have a third part for it (DL-6228).
- One page lists every acceptance line with the test that proves it: `docs/acceptance/final-checks.md`. A test fails when a line loses its proof.
- New walks try every page, link, address, read and action with two companies, and every permission by direct request. `scripts/money-coverage.mjs` measures how much of the database's money code the tests run.
- Windows are named by their title for screen readers (DL-6221), and every button has the product's letters (DL-6223).

## Small gaps closed (26 Dec 2026)

- Set-up of a new company: one step at a time, a bar on each screen that leads back to the list, no step done without opening it, and a summary of what was really set (DL-6423).
- A page of a part that is not in the plan says so on Home. Referral settings and Promoter pay leave the menu with Loyalty & Offers (DL-6410).
- Settings lists show Saving and the green tick, keep Add beside the list, and say what each switch does and that entries are switched off, not deleted (DL-6411).
- The AI assistant pages give an example of each thing it can do today, and say what stays on the HomeDesk screens (DL-6412).
- Today: "Out now" also lists orders that have been dispatched and are on their way (DL-6413).
- Orders: dispatching a trip again tells only the people for whom something changed, and two people can dispatch the same trip at the same moment (DL-6414).
- Order page: the files of an order show for every role that may see the order, also without "View customers" (DL-6415).
- Free delivery can end at a time of the day, and the wallet page a customer opens shows for which work it is and when it has no end date (DL-6416).
- Vouchers: when you save a flash sale you can tell the staff about it in the same step (DL-6417).
- Loyalty: a page of everybody whose points end in the next 7 days, with a WhatsApp reminder in the company's own words; vouchers given as a welcome reward or for a late delivery now show on the order, on the customer page and on the next order, with one tap to tell the customer (DL-6418, DL-6419).
- Booking page: a branch can let customers add up to 3 photos to a request. Off at first; the page says who sees them, and they are deleted when the request is cancelled before any work on it (DL-6420, DL-6424).
- New complaint: photos can be added on the form, before it is saved (DL-6421).
- Leads: a list of every lead with its status, person and next call, and its download as PDF, Excel or CSV for people with "Export data" (DL-6422).

## Next steps (26 Dec 2026)

- The Owner writes what staff should suggest after an order, for each workspace: a recurring order, an order in another workspace, a message or a follow-up call. It comes up on the order and is answered with done, not now, or the customer said no (DL-6340 to DL-6349).
- A workspace can ask for an answer. It never holds a field person, or anybody while the network is away (DL-6346).
- Customers who said no to a suggested recurring order stand under Recurring orders, Said no (DL-6350).

## Win-back list, scorecards and leaderboard (26 Dec 2026)

- Leads, Win-back list: customers with no finished order for 60 days (the Owner can choose 7 to 730), each once for a call. A new order takes them off. A customer with a "do not contact" flag is never on it (DL-6300 to DL-6305).
- The report Win-back list shows who came back within 60 days after a call, and what they spent (DL-6308).
- Scorecards: everyone sees their own numbers and how each is made; people with "View reports" see their locations. Every number opens the orders behind it (DL-6320 to DL-6327).
- Fewer than five ratings read "Not enough ratings" (DL-6322).
- A leaderboard with the first five names, off until the Owner switches it on (DL-6328).

## A long route comes in parts (26 Dec 2026)

- A phone's map takes 4 stops in one link. A longer route is now offered in parts, so no stop is lost, and an order without an address says that it is not on the route (DL-6219).

## The tracking map shows an area as an area (26 Dec 2026)

- When only the PIN code of an address is known, the customer's map and the dispatch page draw the area and say so, instead of a pin that looks like the address (DL-6218).

## Only photos that arrived count (26 Dec 2026)

- An order is finished, and a verification approved, only with a picture that is really there (DL-6217).
- A proof photo taken without a connection is sent before the finish step, and stays on the phone when the line drops. The phone asks for it while the person is still at the door.

## Photos that never arrived (26 Dec 2026)

- A photo whose sending broke off no longer keeps one of the order's five places. The order page says that it did not finish, and a new one can be sent (DL-6216).

## The route on the phone leads to the address (26 Dec 2026)

- When only the pin code area of a customer is known, the route and Open in maps search for the words of the address instead of the middle of the area (DL-6215).

## Incentive disputes and corrections (27 Dec 2026)

- A person can dispute an incentive that is not paid yet, once, with a reason. An approver keeps it, changes it or rejects it, always with a note; nobody decides their own (DL-6200 to DL-6204).
- A paid incentive is corrected with a plus or minus line in the next payment. A minus larger than the payment waits for the one after (DL-6205, DL-6206).
- "Mark settled" shows first what each person gets, what is taken off and what is left out. Who raises an amount cannot also mark it paid, except the Owner (DL-6207).
- "Correct who did this order" on a finished order, with a reason; the incentives follow (DL-6208).
- Only people who may approve incentives can be chosen as an approver (DL-6209).
- A new kind of incentive rule pays the person who signed a customer up for a recurring order: one amount for the first job, another for each later one, for 12 months or as long as it runs (DL-6210, DL-6211).
- When that person leaves, the Owner is told and may let it go on once, for them or for somebody else, up to a date (DL-6212, DL-6213).
- Reports, downloads and the month-end statement show the amount to pay after a dispute. New report: Incentive disputes (DL-6214).

## Recurring orders (26 Dec 2026)

- A recurring order for a customer: what, where, how often and until when. The customer is called and says yes; then HomeDesk makes each order some days ahead, on a day the location is open (DL-6100 to DL-6102). The other kind puts a reminder call on the list instead (DL-6110).
- One date can be skipped or moved, and the whole can be changed, paused, resumed or stopped, each with a reason. HomeDesk pauses it by itself when nobody answers three times, or when the place, the work, the address or the customer's wish stands against it (DL-6103).
- A photo or document of the customer's approval, two ready messages, a list of the customers who said no, a report, a dashboard tile and a line in the morning briefing (DL-6107 to DL-6111).
- "Make this repeat" on a finished order, and "New recurring order" on the customer page (DL-6112).

## Month-end statement (27 Dec 2026)

- Reports has one page for a month of one location: billed, discounts, received, tips, cash, what is still owed, incentives, driver pay and what is left. "What is left" is not profit, and the company can hide it.

## Bill matching: download a result (27 Dec 2026)

- A finished match can be downloaded as PDF, Excel or CSV by people who may also download reports.

## Morning briefing (27 Dec 2026)

- Each morning at 8 the Super Admin and the Branch Managers get one page about their locations: yesterday's orders, money and complaints, days that nobody closed, and what is planned today. It is also a card on the Today page, and an alert in the bell and on the phone. The company can change the time or switch it off.

## A Quick Entry works for a new number (27 Dec 2026)

- A Quick Entry saves from a mobile number alone, also when the customer is new; the name can be typed there or later (DL-5940).

## Quick Entry buttons save in every company (27 Dec 2026)

- Settings > Quick Entry lists only the branches that offer the workspace, so a new button saves, and only once (DL-5939).

## Open map for a typed address (26 Dec 2026)

- The order page opens the map for every address, also a typed one (DL-5938).

## A first entry with a wrong workspace is refused (26 Dec 2026)

- A first entry sent with a workspace that is not the company's is refused, and nothing is made (DL-5937).

## Comparing a bill photo with the amount (27 Dec 2026)

- Settings, Orders has a switch "Compare photos of the bill with the amount", for the Super Admin, off at the start. When it is on, a new photo on an order with one bill shows beside it whether it matches the bill, differs, or could not be read. It can misread a photo: the typed amount always counts and no order is stopped (DL-5741).

## AI apps and money (26 Dec 2026)

- An AI app connected to HomeDesk can never enter or change money, and never merge or remove a customer, whatever its person may do. These stay on the HomeDesk screen (DL-5257).

## Reports, files and the dashboard's periods (26 Dec 2026)

- One Reports page lists every report a person may see: orders, money, customers, staff and offers. Each shows its totals first, its rows below, and opens the orders behind a figure (docs/reports.md).
- The Owner and people with the right make own reports: they pick the columns and filters, and share them by role.
- Every report comes as PDF, Excel or CSV. The file is made in the background, only its asker can open it, and it is removed after 24 hours.
- The dashboard, the reports, the Money overview and the day-end close read the same figures, so they agree to the rupee. The dashboard can show any period.
- Points, offer and campaign reports count completed orders only, list every offer, and leave out a location the person may not see (DL-5847, DL-5848).

## Safer early presses (26 Dec 2026)

- A button or switch that removes, cancels, pays, or ends someone's access or sign-in protection at once is not kept when it is pressed before the page is ready. It has to be pressed again (DL-5936).

## Points, prepaid balance and free delivery (27 Dec 2026)

- A customer's points, prepaid balance and free delivery, the points, vouchers and memberships on an order, and the offers settings open only for people whose role gives the right to them. The roles that a company starts with see what they saw before (DL-6220).

## Too many sign-in tries in a minute (27 Dec 2026)

- After more than 30 sign-in tries a minute from one internet address the screen says "Too many tries. Wait a minute." (DL-5261).

## A change that met no record says so (26 Dec 2026)

- Changing a customer, address, note, photo, flag or flag type that does not exist, or that you may not see, now says "Not found" instead of "Saved". One that a colleague has already removed is refused as before (DL-5260).
- On a customer's page and in Flag types a button reads "Saved" only when the change was saved. Before, it said so after a refusal too, and said nothing after a saved profile.

## Location IDs (26 Dec 2026)

- A location ID can be 1 to 15 capital letters, digits, hyphens and dots, for example KOCHI-01. An ID left empty fills itself. "Change format", which gave every location a new ID, is gone (DL-3350, DL-5259).
- HomeDesk's console says locations instead of branches (DL-3352).

## Lighter pages with photos and files (26 Dec 2026)

- The order page and other pages where files are added load about 62 KB less, so they open faster on a phone (DL-5935).

## Bells and small gaps closed (26 Dec 2026)

- The bell rings on the morning a call-back is due (DL-5931), and each person can choose a phone alert for every new order (DL-5932).
- A person corrects their own name and mobile number in My profile (DL-5933).
- Record settlement stands on the Pay Later list, a new complaint can name the order it is about, the field screens have the bell, and front-desk staff find the Follow-up list in the menu (DL-5934).

## Sending out with an outside driver (26 Dec 2026)

- An outside driver who is not in the list is added on the dispatch page. A mobile that is there already is not added again (DL-5926).
- The pay of an outside driver without a pay profile is entered on the order page, with a reason, and waits for approval (DL-5927).
- After a cash handover both sides read the amount, who gave it, who took it and the time (DL-5928).

## Settings that did nothing now work, and four new ones (26 Dec 2026)

- A workspace has settings for proof of delivery, several staff on one order, a lead worker with a share, and how a team shares its incentive. A change counts for orders finished after it (DL-5920, DL-5921).
- The person in charge of a child location can approve cancellations and correct finished orders there, when their switches are on (DL-5922).
- "One front desk for every location" opens the orders of every location to the front desk. Money, approvals and complaints stay with a person's own locations, and a location can be closed to a person (DL-5923, DL-5924).
- A location's place on the map also comes from a short map link, or from its PIN code (DL-5925).

## A new entry holds everything the caller says (26 Dec 2026)

- The workspace's own details, up to five photos and a free time slot can be given while the entry is written (DL-5918).
- A known mobile shows its open orders at once (DL-5919).

## The search at the top finds orders (26 Dec 2026)

- By order number or bill number, for everybody, each within what they may see anyway (DL-5916).
- The board lists the orders that still have no mobile number (DL-5917).

## A customer's page shows the whole story (26 Dec 2026)

- Open and past orders, payments with one total, and the ratings the customer gave, each only as far as the person may see it elsewhere (DL-5913, DL-5915).
- Who changed what on the customer's record, and when (DL-5914).

## A trip goes out as one (26 Dec 2026)

- Orders made in one entry have their own page: every order, who has it, and one total (DL-5911).
- One dispatch sends all of them. If one cannot leave yet, nothing moves and that order is named, with a button to open it (DL-5910).

## The order page tells the whole story (26 Dec 2026)

- Staff notes on an order, at the desk and on the phone. The customer never sees them (DL-5901).
- The history shows every step, edit, file, note, message and payment in one list, with the old and the new value (DL-5902).
- The customer's flags stand at the top of the order page and of the driver's page (DL-5903).
- An order kept for later shows why, and the offer that was made. "Other" needs words (DL-5904).
- A wrong photo can be taken off an order, with a reason (DL-5905).
- "Do not pay the driver any extra charge" stands on the slip, the dispatch page and in the message, for an outside driver and only when the customer pays no delivery fee. A message about an outside driver no longer promises live tracking (DL-5906, DL-5907).

## A press right after a page opens is not lost (26 Dec 2026)

- A switch pressed in the first moment after a page opens, before the page's code is running, did nothing and had to be pressed again. The press is now kept and the switch turns as soon as the page is ready (DL-5505).
- On a computer, everything below the page title jumped up by 4 to 56 dots while the page started, so a press could land beside the button. The page now has its final layout from the start (DL-5505).

## Switching mobile sign-in on (26 Dec 2026)

- A company can switch sign-in with a mobile number on only when each of its people has a number of their own that nobody uses for sign-in elsewhere. Until then the switch stays off and Sign-in Rules lists the company's own people who need another number (DL-5256).

## New companies start with their first location (26 Dec 2026)

- Creating a company also asks for its first location: address, and if wanted a name, phone and email. Both are made in one step, in the country that was chosen (DL-3342, DL-5613).
- Company names are 2 to 120 characters, and a new company's support contact starts as its Super Admin (DL-3341).
- Until the set-up of a company is finished, its Super Admin works in the set-up pages, Settings and their own profile (DL-3343).

## Bill matching (26 Dec 2026)

- New page Money, Match bills: a Super Admin, Branch Manager or Cashier chooses a location, up to a year of dates and the bill list of the billing software (Excel .xlsx or CSV). It shows which bills match, where the amount differs, what is only on one side, what is repeated in the file and what could not be read. No bill and no order is changed (DL-6000).
- The file stays on the person's own device. HomeDesk keeps the file's name and the bill number, amount and date of each line, for those who may match bills in that location (DL-6001).
- What is unclear in a file is left unread and named, never guessed (DL-6002).

## The full company download (26 Dec 2026)

- A Super Admin downloads everything the company has at any time: one CSV file for each list, all photos and documents, as numbered zips made in the background from one moment. It replaces the one long stream (DL-6400, DL-6401).
- It asks for the password again or an emailed code. Every Super Admin is told, and each opened zip is in the audit trail (DL-6402 to DL-6404).
- It is found on the Subscription page and in the Audit Trail (DL-6406).

## Bills, balance due and the day-end close (26 Dec 2026)

- Product deliveries: the office enters the bill before the order leaves; without a bill or "No invoice" it stays. In service workspaces the person who did the work still enters it before completing (DL-5701, DL-5702).
- A customer who pays less leaves a balance with a reason. The new page Money, Balance due lists it, with money to give back after a cancelled order (DL-5704 to DL-5706).
- An advance can be taken while the request is entered (DL-5707).
- Photos of the bill, up to 5 per order (DL-5730).
- The day-end close confirms seven groups, keeps the unfinished orders with it, tells everyone who still holds cash, and sends managers and the Owner one line. If a day is not closed by the set time they are told (DL-5721 to DL-5726).
- A driver's pay that depends on the bill or the delivery fee follows a later change until it is approved (DL-5703).
- Two people who correct the same received Pay Later payment at once can no longer take back more than was received (DL-5710).

## The Product Admin Console (26 Dec 2026)

- HomeDesk's own admin console on its own address, with its own three-step sign-in, one table of companies with their terms and payments, every platform action behind a fresh second step, and an activity log nobody can change (DL-5600 to DL-5605).
- Every person gets an 8-digit User ID; Organisation IDs and User IDs are never used again (DL-5601).
- Every staff map counts towards a company's map use (DL-5605).
- A term entered by mistake can be cancelled with a reason, and Console activity says what each change changed (DL-5607, DL-5608, DL-5610). No correction of a term stops a company by accident (DL-5612).
- Each person sees their 8-digit User ID on My profile, and their admin sees it on the staff page. Support asks for it (DL-5601).
- People who were here before get their User ID, and earlier payments their term, in a separate later step.
- The old platform pages stay until the owner's first console sign-in (DL-5606).

## A mobile number that already signs somebody in elsewhere is refused (26 Dec 2026)

- Where people may sign in with their mobile number, a number that already signs somebody in at another company cannot be given to a person. Before, it was accepted and then neither person could sign in with it (DL-5254).

## Choose which staff alerts also go by email (26 Dec 2026)

- Settings, Notifications lists every alert HomeDesk sends to staff, with a switch per alert for browser push and for email. The bell always shows every alert. Emails start switched off for every company: the Super Admin turns email on for the company, then picks the alerts. Browser push stays as it was (DL-3520 to DL-3523, DL-3527, DL-3530, DL-5251).
- A company can write its own words for each alert, in the app and by email, with a preview and a reset to the default. The same texts are under Message templates, Staff alerts (DL-3525, DL-3531).
- The Audit Trail shows when the nightly tamper check last ran and whether it passed (DL-3532).

## A suspended company sees why (26 Dec 2026)

- People of a company whose subscription is suspended can sign in and see one page: that it is suspended, since when, and until when their records are kept. The Super Admin also sees the plan and how to renew. Every other page stays closed. Before, they were signed out without a reason (DL-3360 to DL-3364).

## Your company's words on one page (26 Dec 2026)

- Settings has a page "Terminology" with every word a company may rename: the word for a location and for the person in charge of one, for a customer and for the front desk, each with its default and a Reset button. The words left Organisation Profile; nothing about the words themselves changed (DL-3320, DL-3321).

## Four totals on top of the Money overview (26 Dec 2026)

- The Money overview starts with this month in four figures: Recorded, Pay on delivery, Pay Later open and Advance taken. Recorded is money that came in, compared with the same days of last month; tips are named on their own line and not added in, and the pictures below say that they include them (DL-2180 to DL-2185, DL-5250).

## Money overview: a Pay Later order counts once (26 Dec 2026)

- The two pictures on the Money overview (money each day, and how customers paid) counted an order put on Pay Later when it was put on Pay Later and again when the customer paid, so the figure was shown too high. They now count money when it comes in. Points and prepaid balance used on an order are left out the same way. Only these pictures were wrong: no stored amount was wrong, and the statement, cash in hand and end-of-day figures are not changed (DL-5245).

## Sign-in rules have their own page (26 Dec 2026)

- Settings has a page "Sign-in Rules" for the Super Admin: the automatic sign-out time and sign-in with a mobile number moved there from Organisation Profile, beside an optional daily sign-out time and the list of everyone's signed-in devices (DL-3140, DL-3141, DL-3142).
- The list of signed-in devices says so when it could not be read, instead of looking empty.

## Pick a location once, in the top bar (26 Dec 2026)

- People who work in two or more locations get a location picker in the top bar (in the left menu on smaller screens). Home, the workspace home, the dashboard, the daily job sheet and route batches open on the picked location, the clock follows it, and the choice is remembered on that device (DL-3460, DL-3461).

## Email goes out through Zoho CPaaS (26 Dec 2026)

- HomeDesk's emails are sent by Zoho CPaaS (India) instead of Resend, from the same address. Nothing of Resend is left in the code (DL-6500).
- A failed email is tried once more, then the screen says "We couldn't send the email, try again."; the failure is logged without the address or the code (DL-3852, DL-6501).
- Supabase's own sign-in emails go through HomeDesk's one sender too; HomeDesk accounts never receive them (DL-3850).

## Cash in hand is listed at one location (26 Dec 2026)

- With a location picked, the cash page and Today counted a person's or outside driver's cash at every location where they had ever taken cash, so the same cash was shown at two locations. It now stands at the location where they last took cash. The total of all locations and every stored amount are unchanged (DL-5253).

## Extra locks behind the screens (26 Dec 2026)

- The last six internal tables have their row rules on, and the browser loads script files only from HomeDesk's own address. Nothing changes for anybody who uses HomeDesk (DL-5255).

## Merging customers with a map point (26 Dec 2026)

- Two customers can be merged also when an address of theirs has a map point (DL-5422).

## Phone numbers can be hidden on screen (26 Dec 2026)

- Settings, Organisation Profile has a switch "Hide phone numbers on screen", for the Super Admin, off at first. When it is on, staff screens show only a customer's last four digits. Screens that are already open follow within half a minute. A tap still calls the full number, and the printed delivery slip keeps it (DL-3470, DL-3471).

## Money, tracking, customers and the order's request (26 Dec 2026)

- Day-end close names every order still out with staff, sent out or started, with the person who has it (DL-5411).
- Receive cash lists every outside driver who holds money from the branch's orders (DL-5413). The cash screen fits a phone (DL-5412).
- The advance of a cancelled order can be refunded from the order page (DL-5414).
- The customer's tracking page prints the time on the branch's clock (DL-5415).
- New customers from an order, a booking or the file import belong to a branch, so the branch filter finds them (DL-5417).
- "Edit request" on the order page changes the need, the day, the time window and the address. An address typed on an order stays when its mobile number is added later (DL-5419).
- One order of a trip can go out with a team or a lead worker, also when another order of the trip takes none (DL-5421).
- A company at its plan's branch limit reads the limit (DL-5416). The sign-in pages carry one line with the maker's name (DL-5418).

## The date beside the clock is the company's choice (26 Dec 2026)

- Settings, Organisation Profile has a switch "Show the date beside the clock", for the Super Admin. Companies that exist today keep the date; new companies start without it (DL-3401).

## A press in the first moment of a page counts (26 Dec 2026)

- A button or switch pressed before a page has finished starting is no longer lost: it looks pressed and waiting, and acts once when the page is ready. Pressing it again in that moment does not make it act twice (DL-5900).

## Sign-outs, failed sign-ins and a tamper check in the activity log (12 Dec 2026)

- Every sign-out (with the reason, such as signed out, idle or ended by the Owner) and every failed sign-in (wrong password, wrong code, too many codes) is now in the activity log (DL-3500 to DL-3502).
- Every activity log entry is linked into a tamper-evident chain, and a daily check confirms nothing was changed or removed; a failed check shows in the log (DL-3503 to DL-3505).

## One way to print dates, times and lengths of time (26 Dec 2026)

- Orders, the board, New entry, leads, Today and the field pages print dates and times in the company's own format, and an order's pages in its branch's own. Long waits read "13 d 23 h" instead of "335 h 21 min" (DL-5410).

## Photo details (26 Dec 2026)

- A company's own detail that holds a photo can be filled, on the order page and on the phone (DL-5409).
- A photo already on the order can be used for such a detail, also when the order has all its photos.

## Delivery slip, workspaces and Quick Entry icons (26 Dec 2026)

- The delivery slip sends the driver to the address's exact point, corrections included, and prints words for a location link instead of a code (DL-5407).
- Settings > Workspaces says when a workspace is not switched on anywhere yet (DL-5408).
- Quick Entry buttons show the icon chosen for them in Settings.

## Counts and names read right (25 Dec 2026)

- "1 person", "1 lead", "1 order": every counted word agrees with its number, on every screen and in every notification (DL-5406).
- LIGHT BLUE IT SOLUTIONS is written the same way everywhere, and the Plans page says that prices are not set yet.
- On the field staff's cards each timer's label stands above its value instead of running into it.

## New entry form and the waiting-order alert (26 Dec 2026)

- New entry: every required box shows its own error when you save, the mobile number included, and the first one comes into view. The location message names every choice on offer (DL-5404).
- The waiting-order alert stays away on every page after Dismiss, until the next reminder. The red count and the sound are unchanged (DL-5405).

## Order steps (26 Dec 2026)

- An order that is ready to go out has one Dispatch button. It asks for the person when nobody is on the order, and sends it out in one tap when the crew is already chosen. The plain "Move to Dispatched" button, refused without a person, is gone (DL-5401).
- When a step is refused because a detail is empty, the message names the detail and its box opens, on the order page, on the dispatch panel and on the field person's phone (DL-5402).
- The timers stop when an order is completed or cancelled. The order page, the Delivered column and the phone show one figure, the total time the order took (DL-5403).

## Failures are noticed, and phone alerts can go out (25 Dec 2026)

- A scheduled job that fails, stops or goes quiet is now written down and reported, instead of ending as "succeeded" (DL-5210 to DL-5213).
- /api/health tells the outside uptime check whether the service, its database and its scheduler are well (DL-5214).
- Phone and desktop alerts are sent every minute, also when nobody has HomeDesk open (DL-5215).
- The every-minute job skips minutes when nothing can be due (DL-3600 to DL-3605).
- The list of database functions the app can call is checked on every change (DL-3641, DL-5216).

## Vouchers can be made again (26 Dec 2026)

- Settings, Vouchers and coupons lists the company's workspaces, so a new voucher saves; Settings, Loyalty points lists them too (DL-5400).

## Feature ledger (26 Dec 2026)

- New list of every promise made for HomeDesk, from the phase documents and from requests in chat, with its true state, proof and the milestone where it gets finished: docs/feature-ledger.md (DL-5500).

## Fast typing is no longer lost on save (26 Dec 2026)

- On a slow device, text typed while a page was still opening could vanish, or a save could go without it. The page now takes the text over before any button acts on it (DL-5503).

## The admin console's address is reserved (26 Dec 2026)

- The address set aside for HomeDesk's own admin console shows only "Not found" until the console is ready. No company page or sign-in opens there (DL-5502).

## A bill photo reader (26 Dec 2026)

- HomeDesk can compare the total on a bill photo with the amount typed, in the person's own browser. It came without a switch on any screen; the switch followed on 27 Dec (DL-5740, DL-5741, docs/bill-photo-check.md).

## Activity log and notifications, as the SaaS standard asks (11 Dec 2026)

- Each new activity log entry keeps the person's name as it was then and the device used (DL-2920 to DL-2922).
- The Activity log filters by location and by area, and each staff member has an Activity tab: what they did and what was done to their account (DL-2923, DL-2926, DL-2928).
- The Owner, and roles given the new "Download activity log" permission, can download the log as a spreadsheet file; each download is itself logged (DL-2924, DL-2925).
- My profile lists my own last 20 sign-ins (DL-2927).
- Settings > Notification channels: in the app is always on; the Owner can switch browser push off for the company (DL-2940, DL-2941). Bell notifications older than 90 days are removed daily (DL-2942).

## Speed gate no longer counts other tests' work (11 Dec 2026)

- The automatic speed check now waits until the other browser checks are quiet before it counts a page's database trips, and needs two counts that agree. Before, it sometimes counted other tests' trips and failed pull requests that were not slower (DL-2838).

## Typing while a page opens is kept (11 Dec 2026)

- Text typed, a list item chosen or a file picked in the first moment after a page opens is now kept and saved. Before, the box showed it but the screen treated it as empty, and a save could send nothing (DL-3000).
- Pressing Enter on a form in that first moment no longer makes the browser send the form as a web address. On the sign-in page this could put the password in the address bar and the browser history; the form is now sent normally once the page is ready (DL-3001).

## Speed gate (11 Dec 2026)

- The automatic checks now count the database trips of five main pages and time them. A change that makes one of them slower (more trips, or over half a second) fails the checks (DL-2838).

## Screens change at once on a click (11 Dec 2026)

- Every click now shows the new screen's outline straight away, with grey blocks where the data will appear, instead of leaving the old screen up until everything has loaded. The page frame is fetched before the click, as in ShiftDesk (DL-2830).
- The office frame (menu, top bar and banners) now loads its parts together in one round instead of five rounds one after another (DL-2837). Home also reads its setup check and Today board together.

## Faster lists and boards (11 Dec 2026)

- The database's security checks now prepare their work once per connection instead of on every row and every call. Lists and boards read about ten times faster; who may see what is unchanged (DL-2835).

## One less database trip per click (11 Dec 2026)

- Clicks inside the app no longer ask the database whether you are still signed in every time; it is asked at most once a minute, and always on a full page load or a save. If you are signed out from somewhere else, an open screen notices within a minute; it shows no new data meanwhile (DL-2834).

## Lighter background work (11 Dec 2026)

- The three checks the database made every minute (cancel unconfirmed pending leads at the daily time, remind about waiting leads, delay alerts) now run together and are skipped when there is nothing they could do. Same results, far less database time (DL-2832).

## Fewer background checks (11 Dec 2026)

- The bell checks for new notifications every 20 seconds while HomeDesk is on screen and every 30 seconds while the tab is in the background; it never stops, so a new pending lead still rings. The workspace board refreshes every 30 seconds (was 15) while it is on screen, and at once when you come back to it. This leaves the database free for your clicks (DL-2831).

## Screens change at once on a click (11 Dec 2026)

- Every click now shows the new screen's outline straight away, with grey blocks where the data will appear, instead of leaving the old screen up until everything has loaded. The page frame is fetched before the click, as in ShiftDesk (DL-2830).

## Faster access check on every click (11 Dec 2026)

- The check of who you are and what you may do, made on every page, now takes about a thirteenth of the time. Who may see what is unchanged (DL-2833).

## Lead browser test split into steps (11 Dec 2026)

- The lead test that adds, calls and converts a lead now runs as four steps on the same lead, so the slower test machines no longer cut it off. Nothing it checks has changed (DL-2839).

## Stronger customer links (11 Dec 2026)

- Tracking and rating links sent to customers now use longer, harder-to-guess codes (32 random bytes). Links already sent keep working until they expire (DL-2500).
- A branch's booking link is no longer stored readable. Staff see it once, when it is made or when they press "Make a new link", and copy it then. The settings page shows when the link was made. Links already shared keep working (DL-2501 to DL-2503).

## Every save happens once (10 Dec 2026)

- Every save button now sends a one-time key made for that press. If the same press reaches the server twice, from a double tap, a slow network or a retry, the second one gets the first answer and nothing is saved twice. Payments, cash and Pay Later keep their own keys as before The key record keeps only record numbers and states, never names, mobiles, notes, links or codes (DL-2400 to DL-2413, cards TC-P9M10-01 to 04).
- A screen left open from before this change may say "Refresh the page and try again" once.

## Neutral wording (10 Dec 2026)

- Screen hints, the AI connector text, the lead import columns and the platform billing labels no longer name healthcare or India. The company's own customer word (such as Patient) is still set per company. Fallback country, time zone and currency values are unchanged and will be handled with the later phone and country steps (DL-2300).

## Page buttons in the top bar (5 Dec 2026)

- On a wide desktop screen (1280px and up) each page's buttons, and the Branch choice on Home and the workspace boards, now sit in the top bar beside the page title, as in the approved prototype. The page keeps its status line. On narrower screens the buttons stay in the page, and the customer page always keeps its buttons in the page. The workspace board's own refresh button now reads "Reload board", as on Home (DL-2012, DL-2013).

## Leads filter buttons always look right (4 Dec 2026)

- The Open, Converted, Any time and other filter buttons on the Leads list (and the convert pages' buttons) showed unstyled when the page was opened directly. They now load their styling on every visit (DL-2220).

## The page title in the top bar, search in the left menu (4 Dec 2026)

- On a desktop screen the page's title and its "updated" line now sit in the top bar, as in the approved prototype. The search box moved into the left menu, under the HomeDesk name. Buttons stay where they were, and phones are unchanged (DL-2011).

## "Still there?" sign-out warning covers the whole screen (4 Dec 2026)

- The warning before an idle sign-out now dims and covers the whole screen, above the left menu, on office, field and console screens, with Stay signed in in reach. It used to be squeezed into the top bar (DL-2010).

## The approved look, the prototype's measurements (4 Dec 2026)

- Every office screen now uses the prototype's sizes: a one-line page title with the section name beside it, slimmer 34px buttons, tighter spacing between panels, quieter panel titles and a top bar in the page colour (DL-2008).
- The workspace board shows its stages as equal columns, so a whole pipeline fits across a laptop screen. Columns still wrap instead of scrolling sideways.
- Field phone screens keep their large buttons. No button, word or rule changed.

## Location link browser test stays correct after 3 AM India time (3 Dec 2026)

Fixed

- The location-link browser tests used the seeded Pending lead, which the 3:00 AM auto-cancel rightly cancels; a run that crossed 21:30 UTC then failed with "You cannot change this order". They now use the seeded confirmed order and run one after the other, because placing a pin ends that order's open links (DL-2100, DL-2101). Test only; no product change.

## P3-M4 Photos on a complaint (Phase 3 step 10 follow-up)

Added

- A complaint can carry up to 6 photos (JPG, PNG, WebP or HEIC, 5 MB each). People who manage complaints in the branch add and remove them from the complaint screen; anyone who can see the complaint sees and opens them. A closed complaint takes no new photo and loses none. A photo is removed only with a reason and goes to the recycle bin (DL-1320 to DL-1327).
- Photos sit in the private file store in the customer's folder, open only through 10-minute links, and are erased with the customer's other files when the customer's personal details are removed.
- Waiting for Tier C approval: TC-P3M10-07 to TC-P3M10-09.

## The approved look, foundation (3 Dec 2026)

Changed

- Every screen now wears the approved prototype look: a green-tinted page, white rounded panels that lift on hover, the logo icon's green-to-lime blend (with dark text) on primary buttons, switches, the open tab and tile tops, a slow colour drift, a ripple on press and a tab thumb that slides. Reduced motion stops all movement (DL-2000, DL-2003).
- Each workspace is now its own row under Workspace home in the left menu, with its own pending-lead count; the workspace tabs on the workspace home are gone (DL-2001, DL-2002).
- Late orders on the board get a thin red edge instead of a red card (DL-2004).
- Everyone's left menu now starts light; each person can still pick dark on My profile (DL-2007). Waiting for Tier C approval: TC-P3M43-01.
- No button, field, text, rule or permission changed (DL-2006).

## P3-M4 SMS options (Phase 3 step 14)

Added

- Cancellation control: a third choice, "Needs customer code". Staff send the customer a code by SMS and cancel at once with it; without a code the cancellation waits for a manager (DL-1551).
- Change of a customer's mobile sends a code to the new number while the company's switch is on and SMS can be sent (DL-1552).
- "Send by SMS" beside "Send rating link" and "Send tracking link", each behind a company switch (off by default). One tap sends one SMS; the link texted keeps working (DL-1553 to DL-1555).
- Settings, SMS credits and options: three switches for the Owner (DL-1556).
- Platform SMS texts accept a link place, {#url#}, for the link texts (DL-1553).
- From the independent review: a mobile is changed without the code only when the SMS gateway is not set up (a failed check never skips it), and every change without a code is logged with why (DL-1560, DL-1561).
- Waiting for Tier C approval: TC-P3M14-01 to TC-P3M14-04.

## P3-M5 Retention clean-up (Phase 3 step 16)

Added

- Every night HomeDesk removes job photos and proof photos older than the company's limit (default 12 months), on completed or cancelled orders only, and staff location history older than its limit (default 30 days, never more than 30) (DL-1700 to DL-1703).
- Settings, Company, Clean-up of old photos: the Owner sets both limits, can check what would be removed, and is asked once before a shorter limit removes anything (DL-1704, DL-1709).
- One activity-log summary per company per night, counts only; a failure in one company is recorded and the others still run (DL-1705, DL-1706).
- Invoices, money records, points, the activity log, staff documents, customer photos, verification photos and order uploads are never removed (DL-1701, DL-1711).
- Waiting for Tier C approval: TC-P3M5-01 to TC-P3M5-05.

## P3-M2 Membership packages and prepaid balance (Phase 3 step 5)

Added

- Settings, Membership packages: visits, a prepaid balance or both, for a price and a number of days (DL-987, DL-996).
- Customer 360, Memberships and prepaid balance: sell a package, paid at once in one or more modes (DL-988, DL-999); visits and balance left; the Owner extends with a reason (DL-993); share a 7-day read-only wallet page (DL-995, DL-997).
- A new built-in payment mode, Prepaid Balance, for the final payment, spent from the package ending first; it goes back on a correction, a cancel or an invoice cut and is never refunded as cash (DL-989, DL-991).
- Job sheet, Membership visit: one visit on a Completed covered job, given back with a reason (DL-992). Nightly expiry of unused visits and balances (DL-994).
- With Loyalty switched off, memberships and wallet links are read-only, the nightly expiry skips the company, the shared wallet page shows nothing and the Membership packages setting is hidden; a paused company's wallet page shows nothing (DL-1740).
- With Loyalty switched off, prepaid money the customer already paid can still be spent on a bill and is still given back on a cancel or bill cut (DL-1741).
- Waiting for Tier C approval: TC-P3M2-12 to TC-P3M2-16.

## Workspace board and light left menu (1 Dec 2026)

Added

- Workspace home is now a board: one column per stage, the first stage drawn wider because it holds the first entries, a Delivered column last (today's delivered orders), tabs per workspace, and Delayed only and My orders only switches. Every card shows the time since first entry and the time in its stage; delayed cards turn red and sort first (DL-1950 to DL-1953, DL-1956).
- The Owner can switch the Delivered column off per workspace. It only hides the column; delivered orders stay in lists, search and reports (DL-1952).
- New light, compact left menu: big "New first entry" button, six folding groups, counts for pending leads, my leads and open complaints, Settings and the signed-in person at the foot. The menu colour stays each person's own choice on My profile ("Light left menu"); the new menu works in both (DL-1954, DL-1955).
- Waiting for Tier C approval: TC-P3M42-01 and TC-P3M42-02.

## P3-M6 follow-up: voucher reward for the new customer

Added

- Settings, Referrals: "Voucher" is now a reward for the new customer, chosen from the company's vouchers. It is recorded on the referral when it is rewarded and shown on the job card; staff apply it on a later bill like any voucher (DL-1419, replaces DL-1407). Only vouchers switched on, still valid, not single-use coupons, and open to everyone or VIP customers can be chosen; one switched off or ended by the time of the reward is not given; after the sale is cut to zero the job card says the voucher is taken back (DL-1462).
- Waiting for Tier C approval: TC-P3M6-07.

## P3-M33 Everyday work while Loyalty is switched off (fix to Phase 4 step 3, 1 Dec 2026)

Fixed

- With the Loyalty module off by plan or override (while the company's own loyalty settings were still on), no job could be marked Completed. Jobs now complete and earn no points while Loyalty is off; late jobs get no compensation (DL-1840, DL-1841).
- Pay Later works whatever the Loyalty switch: customer wallets follow Money, not Loyalty. The prepaid part of a wallet still follows Loyalty (DL-1844).
- Cancelling a job paid partly with points or carrying a voucher, and cutting an invoice paid with points, work while Loyalty is off; points and vouchers already given are settled as before (DL-1842, DL-1843).
- Free delivery is paused while Loyalty is off, so delivery can be charged; it comes back when Loyalty is on (DL-1845).
- An urgent surcharge can be taken off a job while Loyalty is off; marking a job urgent stays refused (DL-1847).
- A workspace can be added or linked to a branch while Loyalty or the Appointments add-on is off, so a company on the Core plan can finish its setup wizard; no free delivery ending alerts while Loyalty is off (DL-1848).
- Waiting for Tier C approval: TC-P3M33-01 to TC-P3M33-05.

## P3-M6 Referrals and promoter pay (Phase 3 step 6)

Added

- First entry and the job sheet: an optional "Referred by", found by the referrer's exact mobile number (name only, no browsing). Only a new customer can be referred, never by themself (DL-1402, DL-1409, DL-1410).
- The reward is paid once, when the new customer's first job is Completed: referral points to the referring customer (and the new customer when the company chose Points) that expire like earned points, and a promoter pay line at the company's amount at that moment (DL-1401, DL-1403, DL-1406).
- Earnings, Promoter pay: approve, reject with a reason, and mark settled, with the same rules as incentive lines. Staff promoters see their own lines under My earnings (DL-1400, DL-1405).
- No double pay: a staff promoter who also made the first entry gets promoter pay only; if it is rejected, the first-entry incentive comes back (DL-1404).
- Settings, Referrals and promoters: the switch (off by default), reward amounts, and the promoters list (staff or outside people; never deleted). A waiting referral can be cancelled with a reason (DL-1408).
- Review fixes: only a job with a sale pays, and a sale cut to zero takes the reward back; only an existing customer can refer; the search and the job card show a customer only to people who may see that customer (DL-1413 to DL-1417).
- Phase 4: promoter pay belongs to Loyalty. With Loyalty off or the company not Active, referrals and promoter pay are read-only, and completing a job or correcting a sale is never blocked by a referral (DL-1418).
- Waiting for Tier C approval: TC-P3M6-01 to TC-P3M6-06.

## P4 module switch: Loyalty screens from Phase 3 step 7 (1 Dec 2026)

Changed

- With the Loyalty module off, the Settings rows and pages for loyalty, vouchers and delivery offers are hidden, and so are the offers, voucher and points cards on the job sheet, the free delivery, points and VIP cards on Customer 360, and the urgent and free-delivery parts of first entry (DL-1519).
- Urgent surcharges follow the Loyalty switch in the database write guard, as planned in DL-1519 (Phase 3 document, module 7).
- A unit test now fails if a menu row and its page disagree about which switchable module they belong to.
- Campaign results and the points and voucher reports (PR 70), with their CSV download, follow the Loyalty switch (Phase 3 module 7).
- Booking link (PR 71): a paused company's link answers not_found like a wrong code, and its open sessions stop (DL-1521); appointment slots need the Appointments add-on (DL-1517). The Appointments page follows the add-on in the menu and page guard.
- Incentive calculator: the sliding amount is timed on the frames' own clock, so it never shows a wrong or negative amount while it moves (this also made one unit test fail now and then on a busy machine).

## P4-M3 Hidden onboarding and setup wizard (Phase 4 steps 4, 5 and 9)

Added

- Super admin, hidden page /platform/onboard (in no menu): creates a company with its plan, cycle, allowed branches, paid until, add-on and Owner, and shows the Owner's one-time set-up link (24 hours, once) with WhatsApp, email and copy buttons (DL-1535 to DL-1539).
- Setup wizard for a new company's Owner: nine steps, each opening the screen where it is done; progress saved; steps 1 to 3 needed; reopened from Settings until finished. Existing companies never see it (DL-1540 to DL-1543).
- Map usage per company: already on the company list since step 2 (DL-1544).
- Waiting for Tier C approval: TC-P4M3-01 to TC-P4M3-04.

## P4-M2 Module switch, plans, branch limits, company states, SMS price (Phase 4 steps 3, 6, 7 and 8)

Added

- Module switch layer: each company's modules come from its plan, its overrides and the Appointments add-on. A module that is off disappears from menus and pages, and its records become read-only (never deleted), enforced in the database for every door (DL-1517 to DL-1519, DL-1531).
- Super admin, company page: change plan (upgrade now, downgrade from the next billing cycle), billing cycle, module overrides, Appointments add-on, allowed branches, state with reason, paid until, record and reverse payments, SMS credit price, and removal (DL-1523 to DL-1528, DL-1532).
- Super admin, Plans: edit name, branches included, prices (empty = Not set), offered or not, modules; platform default SMS price (DL-1524, DL-1532).
- Branch limit: "Your plan allows N branches. Contact HomeDesk to add more." (DL-1522).
- Company states: read-only companies see a banner and cannot change anything; suspended companies are signed out and their public links stop; hourly automatic moves after paid until; payments bring a company back (DL-1520, DL-1521, DL-1526, DL-1527, DL-1533).
- Removal: only 7 days after scheduling, with the typed name and a reason; deletes the company's data, sign-ins and files, keeps its billing records and state history (DL-1528, DL-1529, DL-1534).
- Owner's full download: one file with every company record and the list of stored files, from Settings or (for a company scheduled for removal, the Owner only) the only screen left after sign-in (DL-1529).
- Review fixes: a manual move to Active needs a paid until of today or later; customer location links stop for paused companies; free delivery and compensations follow Loyalty; the hourly run handles each company on its own; removal stops with "busy" instead of waiting on locks; the server key cannot call removal steps directly; file removal works in batches; onboarding refuses a past paid until; payment money uses the plan currency.
- Waiting for Tier C approval: TC-P4M2-01 to TC-P4M2-09.

## P4-M1 Platform core (Phase 4 steps 1 and 2)

Added

- Plans (Core, Growth, Full) and which modules each includes; prices and branches included are "Not set" until Ibrahim sets them (DL-1501 to DL-1503).
- Every company has a subscription (plan, cycle, allowed branches, paid until, state, Appointments add-on), module overrides, an append-only state history, append-only subscription payments with full reversals, and append-only SMS prices. Existing companies are on the Full plan, Active, so nothing changes for them (DL-1504 to DL-1507).
- Two platform roles: Super admin and Support. Support sees everything the Super admin sees and can change nothing (DL-1500, DL-1508, DL-1509).
- Platform console: a company list with plan, state, branches used of allowed, paid until, SMS credits, map loads this month and filters (DL-1515); each company page with subscription, modules, payments, state history, SMS price and a read-only summary of its data (DL-1510); Plans; Platform users with add, set-up links, role change, switch off and on (DL-1511 to DL-1513).
- Fixed: the Super admin's staff account buttons on a company page were blocked before reaching the server (DL-1514).
- Waiting for Tier C approval: TC-P4M1-01 to TC-P4M1-08.

## P3-M3 Campaign results and reports 17, 18, 28 (Phase 3 step 8)

Added

- Points report (report 17): points issued, redeemed, expired and given back, the balance, what expires in 30, 60 and 90 days, by location and by month. No customer names (DL-1491).
- Offer usage (report 18): each voucher, coupon and flash sale with uses, uses given back, discount, customers, sales and budget; coupons show codes used (DL-1493).
- Campaign results (report 28): offers, lead campaigns by name and referrals, each with its own empty state (DL-1494).
- Download as CSV for people with "Export data"; each download is logged first (DL-1495). Three menu rows in Reports and history.

Changed

- Nothing existing. No new permission and no money write.

## P3-M9 Booking link and Appointments add-on (Phase 3 step 9)

Added

- Each branch's booking link (/b/<link>): customers prove their number with a code by SMS, then request a visit or delivery; Book again from their last requests, saved addresses, current location, pin-code check (DL-1441, DL-1446, DL-1447, DL-1455).
- Limits against misuse: per address, per link and per mobile per day, a hidden robot field (DL-1442, DL-1443). Before SMS is set up the link shows "Please call us to book" and sends nothing (DL-1448).
- Requests become jobs with source "Booking link" and no first-entry person, or pending leads where the workspace uses them; the branch is notified (DL-1444 to DL-1446).
- Appointments add-on: time slots per workspace per branch, an Appointments week view, and an Appointment panel on the job sheet; cancelling a job frees its slot (DL-1449, DL-1452).
- Settings, Orders, Booking link and appointments: company switches (Owner), each branch's link, copy and WhatsApp share, a new link, slot settings (DL-1450).
- Waiting for Tier C approval: TC-P3M9-01 to TC-P3M9-06.

## Staff documents (Phase 3 step 12)

Added

- Staff documents (Reports and history, for the Owner and "View staff documents"): everyone's ID proofs, licences and vehicle papers, soonest expiry first, with totals of expired and expiring, an "Expired or expiring" filter, and one person's documents with an add form (DL-1472, DL-1479).
- My profile, My documents: every staff member adds their own document from the phone; they see the expiry state, never the number, and cannot open the file (DL-1473).
- Files in their own private store; opening one is logged first, then works for 60 seconds (DL-1471, DL-1477). Only the Owner removes a document, with a reason; nothing is deleted (DL-1474).
- The Owner gets a bell notice when a document expires within 30 days (DL-1476).
- Settings, Company and team, Staff document types (DL-1478).
- Waiting for Tier C approval: TC-P3M13-01 to TC-P3M13-05.

## P3-M3 Free delivery, urgent surcharge and late-delivery compensation (Phase 3 step 7)

Added

- Settings, Orders, Urgent and late delivery: per workspace, the urgent surcharge, the promised time after Dispatched (default 120 minutes) and the compensation for a late order (none, points or a voucher, with or without approval) (DL-1432, DL-1437).
- Urgent orders: a switch at first entry and on the order page; the surcharge is added to the bill as its own line; taking it off needs a reason; urgent orders show a red badge at the top of their board column (DL-1421 to DL-1425, DL-1435).
- Customer page, Free delivery: give it for chosen workspaces with or without an end date, remove it with a reason; while active, no delivery fee can be charged on covered orders; a notification seven days before it ends (DL-1426, DL-1427, DL-1433, DL-1434).
- Late deliveries: a compensation is suggested when an order is completed later than promised; approvers approve or decline it on the order page, or it is given at once; points are added to the customer's balance (DL-1428 to DL-1431). When a surcharge comes off a bill paid with points, the points go back to the customer at once (DL-1438).
- A free-delivery voucher coming off a bill that free delivery covers keeps the delivery fee off; removing it or cancelling one job of the trip works (DL-1440b).
- Waiting for Tier C approval: TC-P3M7-01 to TC-P3M7-06.

## Earnings speed test fix (test only)

Fixed

- Database test 89_earnings_speed no longer fails in the first days of a month: its load jobs now always include 1,200 inside the current month. The checks themselves are unchanged (DL-1810).
- Waiting for Tier C approval: TC-P3M31-01.

## P3-M2 Vouchers, coupons, flash sales and VIP (Phase 3 step 4)

Added

- Settings, Vouchers and coupons: % off with a maximum, an amount off or free delivery; minimum bill; workspaces and branches; everyone, VIP, new customers or named customers; staff pick, automatic, a typed code or single-use coupons; start and end; flash-sale days and hours; budget, total uses and uses per customer; who can apply. Coupon codes made in batches and downloaded as a CSV file (DL-982, DL-984, DL-985).
- Job sheet, Voucher: pick a voucher that fits the job (an automatic one comes already chosen) or type the customer's code, type the bill before discount, and HomeDesk shows the amount to give off in the billing software. One voucher per job; remove it with a reason (DL-942, DL-943, DL-945, DL-983, DL-986).
- Budgets and limits are never passed, even by two staff at the same moment (DL-944). A cancelled job releases its voucher and frees its coupon code (DL-978).
- Flash sales follow the company's time zone, counting the end minute (DL-981). A voucher and points on the same job are refused both ways unless the company allows it (DL-980).
- Customer 360, VIP and VIP since, switched by people with "Set VIP"; automatic VIP every night above the company's 12-month sales amount, set on the Loyalty points page (DL-941, DL-979).
- Waiting for Tier C approval: TC-P3M2-07 to TC-P3M2-11.

## P3-M2 Loyalty points (Phase 3 step 3)

Added

- Settings, Loyalty points: switch, earn percentage, workspaces that do not earn, earning on Pay Later, expiry months or never, minimum points to use. The Loyalty Points payment mode now follows this switch (DL-927).
- Points are earned when a job is Completed, as a batch with its own expiry (DL-928, DL-936).
- Job sheet, Loyalty points: use points as part of the final payment with a code sent to the customer's own number; nearest expiry is spent first. When no SMS can be sent, the Owner or a branch manager uses them without a code (DL-931, DL-938, DL-939).
- Give points back from a points payment line, and a cancelled job gives back every point it was paid with (DL-929, DL-930, DL-932).
- A cancelled job's advance can be given back as points that never expire, instead of cash (DL-940).
- A Pay Later write-off takes back the points that the written-off sales earned (DL-933). Nightly expiry (DL-934). Corrections by hand with a reason (DL-935).
- After the independent review: a doubled "Use points" takes points once, even when both arrive at the same moment (DL-1030); points paid on a bill go back as points, never as cash, when an invoice correction or a lower delivery fee leaves the bill over-paid (DL-1031); a points debt counts until it is repaid (DL-1032); a write-off reverses at the rate points were earned (DL-1033); advance points only on cancelled jobs (DL-1034). Second round: earned points go down in proportion when the invoice is cut after Completed (DL-1035), and a write-off on a bill paid partly in cash takes back only the Pay Later part's points (DL-1033).
- Customer 360, Points: balance (red below zero), batches, what expires in the next 7 days with a WhatsApp reminder, and the list of movements (DL-937).
- Waiting for Tier C approval: TC-P3M2-01 to TC-P3M2-06.

## P3-M4 Complaints, redo visits and escalation (Phase 3 step 10)

Added

- Complaints (Customers menu): list with Open, Resolved, Closed and All tabs, search, "assigned to me", new complaint (also from a job or a low rating), detail with history, notes, hand-over and status steps (DL-946, DL-947, DL-953, DL-954, DL-955).
- Escalation: an unsolved complaint goes to the branch managers and then the Owner after the hours set in Settings, Complaints and redo visits (DL-948).
- Redo visits from a job sheet: a linked job with a reason; by default no incentive and no invoice needed; a company switch decides whether drivers are paid for redo trips (On by default); only the Owner changes the three switches (DL-949 to DL-952, DL-990). A redo visit does not raise tiers while it earns no incentive.
- Bell and push alerts for a complaint given to you and for escalation.
- Waiting for Tier C approval: TC-P3M10-01 to TC-P3M10-06.

## P2-M8 Customer location by link (Ibrahim's request of 23 Nov 2026)

Added

- HomeDesk's own one-time location link: the customer opens it, allows location, the point is saved on the order and the page closes itself. Blocked location explains how to allow it, or the customer can paste a Google Maps link (DL-1200, DL-1201, DL-1212).
- Send the link on WhatsApp to the typed number or another number, by email (once email is set up) or copy it, from first entry ("Location link" as the way the location came) and from the job sheet (DL-1203, DL-1206).
- A map of the customer's location on first entry, the job sheet and the field phone, with "Open in Maps" and coordinates; change it any time by a new link, a Google Maps link or dragging the pin, with an append-only history (DL-1204, DL-1205, DL-1208).
- Settings, Location by link (Owner): on/off, hours a link works (24) and saves per link (1) (DL-1202, DL-1209).
- From the independent review: every way the point moves is in the history; a staff pin stops older links; cancelled orders' links end; a link only goes on the orders its own entry made; the job sheet says when a link never reached the order; a real link always works on a shared mobile network (DL-1214).
- Waiting for Tier C approval: TC-P2M8-01 to TC-P2M8-06.

## AI connector (connect Claude, ChatGPT or any MCP assistant)

Added

- Settings, AI connector: the Owner turns the connector on for the company (off by default; off disconnects every assistant). People whose role has the new permission "Connect an AI assistant" (the Owner always does) copy the connector link and add it to their AI assistant. The page lists connected assistants with Disconnect; the Owner sees the whole company's (DL-1000 to DL-1002, DL-1010).
- The connector link (`/api/mcp`) with HomeDesk's own sign-in and Allow screen. The assistant acts only as the person who allowed it: it can read orders, customers, leads and today's board, create a first entry, move an order's stage and add a customer note. It can never record money, cancel, delete or change settings, even for the Owner (DL-1003 to DL-1009).
- The activity log marks every change made by an assistant as "via AI connector" (DL-1006).
- From the independent review: the Owner's assistant is held to the short list everywhere, including company settings, branches, vehicles and job rules. Allow approves only the sign-in request shown on screen. The Allow screen leads with where the assistant returns. A batch counts every call, and at most 10 changes a minute are accepted. An assistant never completes or cancels an order. A reused sign-in code ends its connection. Limits are per assistant rather than per internet address (DL-1003, DL-1005, DL-1007 to DL-1009, DL-1013, DL-1014).
- Waiting for Tier C approval: TC-P3M20-01 to TC-P3M20-05.

## Test fix: demo seed uses the company's date

Fixed

- The demo jobs and demo incentive lines in the seed now use the company's date, not the database's UTC date, so the Today board checks no longer fail every evening after 6:30 PM UTC (DL-1307).

## P3-M15 Offline mode for field screens (Phase 3 step 15)

Added

- Settings, Field, Offline mode (Owner, off by default) (DL-1571).
- Field phones keep today's own open jobs and, without a connection, can start and complete them, record payments, and add the proof note and proof photos; nothing else (DL-1570, DL-1578, DL-1587).
- An offline bar on the field screens and an offline screen at /offline that opens without a connection, with the waiting changes and what happened to sent ones; out-of-date saved jobs are said plainly (DL-1577, DL-1583).
- Waiting changes are sent in order when back online through one server-only door that checks every rule again; a resend is recognised by its id; a payment can never be doubled (DL-1572, DL-1573, DL-1575, DL-1585).
- The latest change wins; the change that lost, and any offline payment the money rules refuse, is kept in "Offline changes to review" (Reports and history) for the Owner or branch manager (DL-1574, DL-1582).
- Sign-out sends what it can, then removes saved jobs from the phone; unsent changes stay only for their own person (DL-1579, DL-1589).

## P1-M9 Background runs and people's saves never deadlock

Fixed

- The every-minute runs (pending lead auto-cancel, pending lead reminders, delay alerts) could deadlock with a person's save that added a record to the same job; the database then cancelled one of them. Runs now use a lighter job lock and give up on a busy job for one minute instead of waiting. Same results, at most one minute later (DL-1300 to DL-1306).
- Waiting for Tier C approval: TC-P1M9-60.

## P3-M4 Announcements (Phase 3 step 13)

Added

- Announcements: the Owner and anyone with "Send announcements" write a title and message, pick branches and roles (none switched on means everyone), choose "must be acknowledged", and set when it shows (blank: now, for 7 days) (DL-966, DL-971).
- A banner at the top of every screen, desk and phone, until read; "Dismiss" for an ordinary one, "I have read this" for one that must be acknowledged. A bell notice and, where push is set up, a wake-up (DL-967, DL-968).
- Announcements, in Daily work: what is addressed to me, and for senders the form, what they sent, and who has and has not read each one (DL-968, DL-972).
- A sender or the Owner can take one down; a scheduled one reaches the bell at its start time (DL-969, DL-970).

## P3-M1 Phase 3 schema and SMS credits (Phase 3 steps 1 and 2)

Added

- Every Phase 3 table (SMS, points, vouchers, memberships, referrals, free delivery and compensation, bookings and appointments, complaints, announcements, pin codes, photo checklists, staff documents, offline conflicts, retention) with read rules, ten new permission keys and default settings for every company (DL-900 to DL-911).
- Platform, SMS texts: the super admin adds DLT-registered texts per kind and language; one is on at a time (DL-902).
- Platform, a company: SMS credits with add credits, the credit list and a correction per entry, each with a note (DL-922, DL-924). The company list shows each balance and "low".
- Settings, SMS credits (Owner): balance, the 20% warning, "finished" at zero, the credit list and the newest messages with numbers and codes hidden (DL-925).
- SMS sending through the gateway once it is set up (docs/sms-setup.md); one-time codes with limits for later steps (DL-920, DL-921, DL-923, DL-974). A wrong code try is saved for good even when the action then fails, and a code works only for the customer or job it was sent for (DL-973).
- Messages whose gateway answer never arrives get their credits back after 15 minutes (DL-975). Screens offer SMS only once the gateway is set up, and a code never reaches a browser (DL-976).
- Pin code areas per branch (a warning and a reason, never a block), route batch suggestions, a photo checklist per workspace that must be done before an order moves on, and the technician card (a staff picture on the tracking page when driver details are shown) (DL-956 to DL-965).
- Waiting for Tier C approval: TC-P3M1-01 to TC-P3M1-06.

## Incentive calculator (Ibrahim's request, 23 Nov 2026)

Added

- Earnings, Incentive calculator (desk and field phone): pick a department and one of your own incentive plans, slide the jobs of a month, and see the month's incentive change as you slide. Level marks on the slider, "N more jobs to reach the next level", a job-by-job chart, an optional average sale and fixed monthly pay for the possible total. Worked out by the database with the same arithmetic as real incentive lines; records nothing (DL-1101 to DL-1108).
- Settings, Money, Incentive calculator: the Owner switches it on or off for staff (on by default, DL-1100).
- My earnings shows a button to the calculator when it is on and the person has a plan.
- Waiting for Tier C approval: TC-P3M12-01 to TC-P3M12-04.

## P2-M6 Delivery payment modes (Ibrahim's request of 23 Nov 2026)

Fixed

- Full payment and the invoice are no longer asked at early stages such as Ready for pickup: the job sheet's "Take final payment" button and the money blockers are gone before the last step (DL-853).

Added

- Pay on delivery (default) or Advance payment, per workspace on Settings, Workspaces, with "Set payment for all workspaces" (DL-850).
- The choice per order on the first entry form and the job sheet; Advance payment orders show "Take advance" as the main money action (DL-851, DL-852, DL-859).
- "Collect payment and complete": at the last step, one window takes the invoice number and amount if missing and the payment in one or more payment modes, then completes the job, in one save, on the desk and on the phone (DL-854 to DL-857).
- From the independent review: a window opened earlier cannot save money or an invoice someone else already entered; "Who has the money" in the collect window; the first entry choice is saved on all orders at once or a warning shows; "Set payment for all workspaces" saves in one go (DL-861 to DL-864).
- Waiting for Tier C approval: TC-P2M6-01 to TC-P2M6-05.

## P2-M5 Driver pay (Phase 2 step 4)

Added

- Earnings, Payment profiles (Owner): create, edit and pause profiles made of optional rules that add together: flat per delivery, minimum then per km, distance bands, order-value bands (amount or percent), delivery-fee share, fixed per delivery for full-time drivers, and tips pass-through. A live preview works the payout out exactly as a real line (DL-760 to DL-766, DL-772).
- Assign drivers: the Owner and branch managers give each driver (staff whose role is a driver, or an external driver) one profile from a toggle list (DL-773).
- A payout line is made at dispatch, one per trip per driver, from the distance (branch to farthest stop), order value and fee at that moment. A driver change gives the new driver a line and flags the old one (DL-767).
- Earnings, Driver payouts: lines per driver with Calculated, Approved and Settled; approve and mark settled in bulk with row toggles; change a calculated amount with a reason; correct approved or settled pay with a correction line (DL-769 to DL-771).
- Tips on the job page: a new payment kind outside the bill, in any mode but Pay Later or points; cash tips count in cash in hand; tips go to the driver when the profile passes them through (DL-768).
- My driver pay on the field phone (DL-774).
- Waiting for Tier C approval: TC-P2M5-01 to TC-P2M5-08.

## P2 step 10 Delay alerts and open-hours timers

Added

- Settings, Delay alerts: per workspace, "Send out within" and "Finish within" in minutes, and toggles for who is alerted (assigned staff and driver, branch managers, receptionists). Waiting for Tier C approval (TC-P2M3-50, DL-511).
- Home services that wait too long to be sent out or finished alert the chosen people once, in the bell and by push. Minutes count only the branch's opening hours (TC-P2M3-51, DL-510, DL-512 to DL-515).

Changed

- Cash in hand is overdue after 12 hours of the branch's opening time, not 12 clock hours (TC-P2M3-52, DL-516).

## P2-M2 Pay Later (Phase 2 step 5)

Added

- Pay Later settings (Owner): switch Pay Later on or off and set the default limit; the Pay Later payment mode follows the switch (DL-700).
- Take a final payment on Pay Later, up to the customer's limit; a branch manager can go above it with a reason (DL-701). Branch managers set each customer's limit.
- Pay Later card on Customer 360: owed, limit, still available, oldest unpaid, last reminder and the full history; record a settlement at a branch, by who has the money (cash goes through handover), write off (Owner only), send a WhatsApp reminder (DL-702, DL-706, DL-708).
- Money, Pay Later: who owes what, oldest unpaid first, with the total owed.
- Message templates: new "Pay Later reminder" event with {amount due}.
- Cancelling a job put on Pay Later takes it off the customer's account, never below zero; corrections keep the account in step; merging customers moves the balance (DL-704, DL-705, DL-707).
- Two-connection race checks for the limit, write-off and cancel (DL-709).
- Waiting for Tier C approval: TC-P2M2-51 to TC-P2M2-56.

## P2-M1 Leads and Follow-up list

Added

- Leads: My leads (own leads, due today and overdue first), All leads for managers (filters, give chosen leads to someone else), Add a lead, and the call screen with the mobile large and tap-to-call, the call history, and the outcomes from Phase 2 (call later, no answer, switched off, not interested, wrong number, already a customer). Five unanswered calls close a lead as unreachable. Waiting for Tier C approval (TC-P2M1-31 to 34, DL-600 to DL-612).
- "Interested: convert now" opens First entry with the lead's mobile and name filled in; saving it links the new order to the lead and marks it Converted.
- Lead import from CSV or Excel (.xlsx), up to 5,000 rows and 10 MB, sent in parts so large files with notes go through: column mapping, a preview, shared round-robin among chosen people, repeated mobiles merged, existing open leads skipped, and a file of the rows not imported with the reason.
- Follow-up list: leads due today, win-back and other call items, and (for the desk) deferred first entries whose call-back day has come, with "Only mine".

## P2 step 2 Branch hours and holidays

Added

- Branch page: "Opening hours" with a toggle per weekday and opening and closing times (Monday to Saturday 9 AM to 9 PM, Sunday closed by default), and "Holidays" to add and remove closed days. The Owner and the branch's manager change them; everything is in the activity log. Waiting for Tier C approval (TC-P2M1-50, DL-500 to DL-503).
- First entry warns, without blocking, when the requested day is a closed day or a holiday (DL-504).
- Open-day and open-time reads for recurring orders and delay alerts (TC-P2M1-51, DL-505).

## P1-M8 Order uploads: largest file

Added

- Each upload rule has a "Largest file" the company sets (1 to 5 MB, 5 MB by default) beside "Most files on one order" (1 to 10). A photo that is too large is stopped on the screen with its size and the limit; the server and the database check both limits again (DL-409, TC-P1M8-06). Waiting for Tier C approval.

## P1-M8 Order uploads

Added

- Settings, Order uploads: per workspace, ask for a photo or file on orders and, separately, on recurring orders; optional or needed; photos only or photos and PDF; up to 1 to 10 files; the stage it is needed before (Completed unless another is picked); a short instruction staff see. Waiting for Tier C approval (TC-P1M8-01 to 05, DL-400 to DL-408).
- Job sheet and field phone: an "Order photo" panel to add (camera on the phone), view (10-minute private link) and remove with a reason (recycle bin). An order cannot move to the needed stage without it.

Fixed

- Job photos, verification photos and proof of delivery photos now really reach storage; before, storage refused every job file (DL-406).
- Photos go straight from the phone or browser to private storage, so normal 2 to 6 MB camera photos upload (before, anything over 1 MB failed) (DL-408).

## P1-M5 Pending lead sound

Added

- Settings, Pending lead sound: per workspace, switch the sound on or off, pick one of 12 built-in sounds (each with a Play button), set the volume, and choose whether it repeats while the lead waits and how often (1 to 120 minutes). Waiting for Tier C approval (TC-P1M5-06, DL-175).
- The bell rings the chosen sound for each new pending lead and each reminder, on devices where sound is switched on. The workspace home offers "Turn on sound" once per device; Settings, Pending lead sound has the device switch and a test sound.
- Lead reminders can now repeat every minute (was every 2 minutes at least).

## P1-M5 Phase 1 acceptance run

Added

- Phase 1 acceptance suite: Ibrahim's whole flow end to end (first entry, pending lead, confirm, own stages, dispatch, field phone, payment, completion, gone from the board), every screen at 320, 360, 768, 1024, 1366 and 1920 px, the company switches, the 3 AM auto-cancel, separation and permission spot checks. Report: docs/acceptance/phase-1.md (DL-173).

Fixed

- Field job screen: "Bill and payment" button so the field person can record the payment on the phone (DL-171); completion reasons now read as sentences instead of internal codes.
- Job sheet: receptionists and field staff see who is assigned and who moved the job (DL-170). Waiting for Tier C approval (TC-P1M5-20).
- "No invoice for this job" asks for the reason it always required (DL-174, TC-P1M5-21).
- No sideways scrolling at 320 px on pages whose header has buttons; map credits link underlined.
- Server code runs in Mumbai, next to the database (DL-172).

Not built yet (found by the run)

- Company admin screens: staff, roles, branches, company settings and the activity log screen (Phase 1 sections 4.1 and 13). High; needs its own build step.

## P1-M5 Today board

Added

- The workspace home is now the Today board: pending leads first and largest, with a big live timer of the oldest wait and a link to confirm them; open jobs by stage and what was completed or cancelled today, in total and per branch; who is out now on a map, each with both live timers and "last seen" after 10 minutes; recorded sales today per workspace; cash in hand and overdue per staff member; and what waits for verification. Each tile shows only to the people Phase 1 section 12 names (DL-150). It refreshes itself every 30 seconds.
- Daily job sheet per branch and day (job number, customer, address, workspace, staff, stage), with open jobs left from earlier days marked; "Download PDF" saves it through the print window as a clean A4 sheet (DL-151).
- Ratings today tile: how many ratings came in today, the average stars and how many were low, only for people allowed to see ratings (DL-152).
- Database checks: 73 Today board tests and a speed test at 20,000 jobs (slowest read 64 ms).

Fixed

- After review (DL-154): a carried-over job shows the day it was due; a day over 2,000 jobs says so instead of dropping jobs silently; the Out now area is named for screen readers; the new-lead alert no longer misses a lead when another is confirmed at the same time; the workspace home shows the assigned person's name to receptionists too.

## P1-M5 Messaging and notifications (in progress)

Added

- Customer messages on every job: a button per message template, the message filled in from the job and shown first, then "Open WhatsApp" (wa.me). Every opening is logged on the job. Waiting for Tier C approval (TC-P1M5-01 to 04).
- Rating links after Completed (valid 7 days, one use) and the customer's rating page: branch trade name and job date only, big star buttons, "Sent with HomeDesk". A 1 or 2 star rating alerts the branch manager; a 5-star rating shows staff the Google review prompt.
- Bell in the top bar with the unread count and the last 50 notifications; a large alert on every screen when a pending lead is waiting (Ibrahim's requirement 5).
- Push notifications per device (My profile), with no content inside the push. Nothing is sent until the push keys are added (docs/push-setup.md).
- Settings, Messages and ratings: rating requests on or off, when the Google prompt shows, who sees ratings, and each branch's Google review link. A Ratings list for the people allowed to see them.
- Repeated pending lead reminders: per workspace, on by default, every 10 minutes unless the Owner picks another interval (Settings, Workspaces). One unread notice per waiting lead. Waiting for Tier C approval (TC-P1M5-05).
- Database checks: 87 messaging tests, 23 reminder tests and 25 review-fix tests, including two-company separation of every new table.

- The dispatch screen's "Send tracking link" is now listed in the job's message log ("Tracking link sent from Dispatch", DL-138).

Changed after the independent review

- The low-rating alert names the job but not the stars, so people not allowed to see ratings never see them.
- Sending a rating or tracking message again asks first when the customer's earlier link still works; a replaced rating link says a newer one was sent.
- Pending-lead alerts and notices clear for everyone once the lead is confirmed or cancelled.
- {amount due} shows the bill's balance from the money module, {tracking link} a fresh tracking link from the field module.
- "Job dispatched to you" is now sent to the job's people.
- The bell panel fits narrow phones; a flaky test was fixed.

## P1-M4 Earnings (in progress)

Added

- Incentive rules (Owner): workspaces, branches, who earns (job team or first-entry person), roles, flat per job, percent of recorded sales, or tiers by jobs or sales this month; from and to dates; pause. A rule that has made lines keeps its money terms (rename, pause or end it instead). A preview shows who gets what using the same calculation. Waiting for Tier C approval (TC-P1M4-08 to 12).
- Lines are worked out when a job is Completed and corrected (never edited) when it is cancelled or reopened, or its invoice, team or shares change afterwards. Team split equal, with the lead worker's share, or by set percentages kept per job on the job sheet.
- Incentive lines screen: approve, reject with a reason, and mark settled (paid outside HomeDesk), by person, status, month and branch. Nobody but the Owner decides or settles their own lines.
- My earnings on the phone: the month's lines, totals by status and approved-not-yet-paid.
- Database checks: 100 earnings tests and a speed test at 20,000 jobs (slowest screen about 51 ms locally).

## P1-M4 Money (in progress)

Added

- Money is recorded, never moved: invoice rows typed from the company's own billing software, "No invoice", one delivery fee per trip, and payments (advance, final, split across modes, refund) on a payment panel on every job sheet. A trip is one bill. Nothing is edited or deleted; mistakes get a correction line with a reason. Waiting for Tier C approval (TC-P1M4-01 to 07).
- Completion now needs invoice rows (or "No invoice") and the balance paid.
- Cash in hand on the field phone, and cash handover at the desk with a 6-digit code (2 minutes, 5 tries) that only the field person can type; part handovers; external driver cash without a code, marked "Driver not verified in app".
- Desk statement (Level 1 own, Level 2 everyone), cash overview with overdue cash and drivers above the limit, reverse entries with a reason, and the day-end close with checklist, expected and counted cash.
- Reminders: cash overdue (once a day), day not closed (next morning from 7 AM), handover confirmed, driver above the cash limit. External drivers above the limit cannot take unpaid jobs without a branch manager's override.
- Database checks: 195 money tests and a speed test at 20,000 jobs (every money screen under 20 ms).

Changed after the independent review

- A day still to come can no longer be closed (closing today, then tomorrow, used to push new money onto future dates).
- With "Only the assigned field person" on, advances follow the same rule as the final payment while someone is on the job (DL-098); an advance can never be more than a known bill.
- When the desk records cash as collected by a colleague, that person is told and sees who recorded it.
- Branch managers can allow an external driver above the cash limit from the job sheet; one override covers a whole trip.
- Restarting a handover while the code is being typed no longer fails with a server error.
- A missed day can be closed up to 31 days back (or back to the branch's first money); a mistyped old date is refused.

## Release work (23 Nov 2026)

- Merged to main: core, login, settings, payment modes, customers and jobs, each after its independent review, with its Tier C cards recorded as approved by Ibrahim's chat order of 23 Nov 2026.
- The hosted sandbox has every migration up to jobs and the Demo Healthcare demo rows (docs/hosted-sandbox.md). DEMO signs in there.
- Still to do by a person or with a paid plan: docs/pre-pilot-checklist.md.

## P1-M3 Jobs (in progress)

Added

- Jobs for every company: first entry (one quick form, the mobile number finds the existing customer), pending leads, tenant-defined stages, verification, cancellation with optional approval, trips, custom job details, photos and a 90-day recycle bin. Waiting for Tier C approval (TC-P1M3-01 to 07).
- Workspace home: pending leads first and largest, oldest on top, with a live waiting timer; every open stage on one screen without sideways scrolling; two live timers on every job; Quick Entry buttons; alert when a new lead arrives.
- Daily auto-cancel of unconfirmed pending leads at the company's own time (default 3 AM), typed in any format.
- Every job change records the visitor's real internet address in the activity log (one server-only step, as in sign-in).
- Database checks: 221 jobs tests, including two-company separation of every jobs table.
- Field work on the phone: current and upcoming jobs, Start and Complete with proof, the route through open jobs, and location shared only while a job is in progress (one live order per person). Waiting for Tier C approval (TC-P1M3-08, TC-P1M3-09, TC-P1M3-10, TC-P1M3-11, TC-P1M3-12).
- Dispatch panel on the job sheet: team, transport, vehicle and driver of the job's branch, with the vehicle clash checked by the database on every path.
- Customer tracking page with a 12-hour link, "last seen" for an old point, and driver details only when the company shares them.
- Location history switches: "Keep my location history" on My profile and the Owner's company switch under Settings; switching either off deletes the kept route at once. Every location row goes after 30 days.

Fixed

- A Quick Entry button switched off for a branch no longer works there.
- The workspace home stays quick as jobs pile up (about 45 ms at 20,000 jobs, was 4 to 5 seconds at 2,000); a speed test guards it.
- With "Only the assigned field person" on, jobs nobody is on (external driver, service at the branch) can still be completed (DL-075).
- Duplicate guard: the same mobile with an open job in the same workspace from the last 24 hours warns, with a link; staff continue with a reason (DL-076).
- Job actions can no longer be called directly, only through the server step, so every change has its address in the activity log.
- After Completed, proof and photos follow the edit window; the recycle bin list shows only branches the person can see.
- Smaller fixes: same new mobile saved twice at once, moving back from Dispatched, number pending on a trip, a delivery job losing its address.
- With "Only the assigned field person" on, a job already on its way can no longer be handed to an external driver alone (DL-078).
- The duplicate warning no longer shows the number of a job the person cannot open; two identical saves at the same moment can no longer both skip it (DL-078).
- Setting the mobile on a trip job no longer changes the customer on a cancelled job of the same trip (DL-078).

## P1-M2 Settings (in progress)

Added

- Settings screens: workspaces (with the Pending leads and Verification switches), stages (any number between New and Completed), custom fields, Quick Entry buttons, transport options, vehicles, external drivers and message templates. No tick-boxes, no sideways scroll at any checked width. Waiting for Tier C approval (TC-P1M2-11 to 13). The screens now work on the real database as the signed-in person.
- Database: default stages and messages for new workspaces, default transport options for new companies, 56 more database tests, including fixes from the independent review.

## P1-M2 Customers (in progress)

Added

- Customer records for every company: customers, addresses, notes, flags, photos, and India pin code centres for map positions. One customer per mobile number per company; numbers are cleaned the same way everywhere. Waiting for Tier C approval (TC-P1M2-05 to 11).
- Screens: customer directory with search and filters, customer page (profile, addresses, notes, photos), quick create with live mobile lookup, flag list, CSV import with a dry run, and a global search page.
- Merge, change mobile and remove personal details, each with a reason, a permission and a log entry. Personal details never enter the activity log.
- Database checks: 162 customer tests, including two-company separation of every table and of stored files.

Fixed (independent review)

- Removing a customer's details now really deletes their stored files: the deletions are queued in the same step, confirmed only when storage no longer has the file, shown with "Try again" if not, and retried every night. Stored files never carry the original file name.
- Phone numbers follow the company's country rule in the database; map links only from Google Maps, with coordinates read from the link; pin code kept out of the activity log; uploads only for the uploader's own file record of an active customer; no hint about another company's customers in any error; spreadsheet formulas neutralised in CSV files.
- Merge leaves money rows untouched and counts them for the kept customer through the "merged into" link.
- The customer screens now run on the real database as the signed-in person, and the menu shows the company's own word for customers.
- Re-review follow-ups: the database tells the server from a signed-in person by its database role, not the token; a file that arrives after removal through an older upload link is found and deleted by the nightly job; map links only from listed Google domains; removing details no longer shows an error when file deletion fails afterwards; CRON_SECRET and the exposed-schemas setting are on the before-the-pilot settings list.

## P1-M1 Foundation (in progress)

Added

- Project set up: app shell with left menu, top bar, live 12-hour clock on desktop, refresh button and "new update available" banner.
- Toggle switch, toggle list and per-row table toggle. No tick-boxes exist anywhere, and a test fails the build if one appears.
- Automatic checks on every change: types, lint, tests, tick-box ban, sideways-scroll test at phone and desktop widths, accessibility.
- Core records for every company (settings, branches, workspaces, roles, staff, activity log, notifications), with each company's data kept apart by the database itself. Every company has a 10-digit organisation ID. Waiting for Tier C approval (TC-P1M1-01 to 05).
- Database checks on every change: 819 tests of structure, company separation, permissions, rules and security review fixes.
- Sign-in: username and password, with an email code when the company asks for one, or an email code alone. Phone-first screens that never scroll sideways. Accounts lock after 5 wrong passwords; an internet address with 20 failures in 15 minutes is blocked for 15 minutes. Waiting for Tier C approval (TC-P1M1-06 to 12).
- Set-up and password reset links (24 hours, single use), idle sign-out with a one-minute warning, sign out, sign out of all devices, unblock, disable and re-enable, My profile.
- Sign-in codes are emailed through Resend once its key is added in Vercel (docs/email-setup.md). Until then nothing is sent.
- Super admin: its own sign-in (always with an email code), the list of companies with their organisation IDs, and each company's settings and staff sign-ins.
- Fixes from the independent review of sign-in: HomeDesk checks passwords itself, so the 5-try lock and address limit cannot be skipped by going straight to Supabase Auth; copies of manager roles are protected like the originals; the visitor's internet address can no longer be faked on Vercel; links are used up in the same step that sets the password; account actions log the visitor's address (DL-030).
- Browser checks now sign in for real, and new route checks prove each company sees none of the other's rows and each role can use only its own account actions.
