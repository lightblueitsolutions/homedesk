# Reports, downloads and figures: the rules in plain words

Built in finish plan milestone M5 (decisions DL-5800 to DL-5899). The tests are named beside each part.

## 1. Figures (`99_m5_figures.test.sql`)

One rule per figure. The dashboard, every report, every download and the day-end close read the same rule.

| Figure                   | What it counts                                                                                                                                                            | The date it belongs to           |
| ------------------------ | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | -------------------------------- |
| Orders entered           | Every order, without pending leads and without leads that were dropped before they became an order                                                                        | the day it was entered           |
| Orders completed         | Completed orders                                                                                                                                                          | the day it was completed         |
| Orders cancelled         | Cancelled, dropped leads left out                                                                                                                                         | the day it was cancelled         |
| Recorded sales           | The bills on completed orders, corrections included. A cancelled order never counts, even when it was billed and paid first. Delivery fees and tips never count           | the day the order was completed  |
| Billed                   | Bills and their corrections as they were written, whatever happened to the order                                                                                          | the business date of the bill    |
| Delivery fees billed     | How much the delivery fees moved: a fee typed again counts by the difference, on the day it was changed. Never inside Billed or sales                                     | the business date of the change  |
| Urgent surcharges billed | The same, for the urgent surcharge of an order                                                                                                                            | the business date of the change  |
| Received                 | Payments less refunds, corrections included. Tips are never in it                                                                                                         | the business date of the payment |
| Money in                 | Received, without what was settled by Pay Later, points or prepaid balance: those close a bill, but no money comes in. A later Pay Later settlement counts on its own day | the business date of the payment |
| Tips                     | Tips less corrections of tips                                                                                                                                             | the business date of the payment |
| Refunds, Corrections     | Parts of Received, shown on their own                                                                                                                                     | the business date                |
| Handed over              | Cash given to the desk, less handovers that were taken back                                                                                                               | the business date                |

The day-end close and these figures are the same, each day at each location (`99_m5_day_close.test.sql`).
Received and Tips together equal the payment rows of the day. Billed equals the bill rows of the day.
What was billed on a day never changes afterwards, also when the order is cancelled later, so a closed day
and a report of that day always agree. The four totals and the two pictures on the Money overview show
Money in, so an order put on Pay Later counts once, on the day it is paid, with tips on their own.
Recorded sales and Billed differ on purpose: an order billed on Monday and completed on Tuesday is billed
on Monday and sold on Tuesday.

- **Late order**: an order that passed the company's time limit in Settings, Late orders. It counts on the
  day the clock started. Orders from before the limit was switched on are not in it.
- **New customer**: a customer is new in the month of their first order of all time, in any location, and
  returning in every later month. The total row uses the same rule over the whole period.
- **Conversion rate**: of the leads entered in the period, how many became an order.
- **Cash held, Overdue**: the same figure as Money, Cash in hand. A person's cash stands at
  one location, where they last collected some, among the locations the reader may see (a refund or a
  correction is not a collection). So no reader finds it
  twice, and nobody's cash goes missing for a reader who sees one location only. When no location is chosen,
  closed locations count too.
- **Balance due, Money to give back**: finished bills that are not even today, from the same rule as the page
  Balance due and the day-end close (`app.money_open_balances`). What was paid above a bill by Pay Later, points
  or prepaid balance is put right by correcting that payment, so it stands beside the money, never in it.
- **Driver cost by order**: the pay of a trip shared by the orders that went. The delivery fee counts once.
  Tips are passed on to the driver, so they are not a cost.
- **Incentives**: the amount to pay (`app.incentive_to_pay`). A dispute can change it, and the line-by-line report
  then shows the first amount beside it (`99_incentive_reports.test.sql`).
- **Sales in the points, offers and campaign reports**: the bills on the completed orders that used the offer
  or came from the campaign or referral.
- **Discount to date, Codes used**: over every location, because an offer's budget and codes are the company's.
  A person who does not see every location gets no budget and only their own locations' part.

## 2. Who sees what (`99_m5_reports.test.sql`)

- The Reports page opens for "View reports" or "View money reports". A report is listed only if the person
  may open it; asking for any other report answers nothing.
- A report shows only locations the person can see, and leaves out locations where that part of HomeDesk is
  switched off for them.
- One location at a time, unless the person has "Compare all locations". Then all locations of one type can
  be shown together. Types are never added up.
- Complaints show only to people who handle complaints. In the record of one customer each section follows
  its own part of HomeDesk.
- Each report can have its own View and Download permission beside "View reports" and "Export data".
- Money columns need "View money reports". Customer names and phone numbers need the customer list, or the
  order board at every location in the answer. A column the person may not see is not sent at all.
- "Every lead" opens for people who see All leads, at the locations where they see them. The number of a lead goes
  with that right (`99_m10_leads_download.test.sql`).
- When the company hides phone numbers, reports and files show the last four digits. In words typed by a person a phone number is hidden whole (`app.report_typed`).
- A staff name is shown only when the person may see that colleague; otherwise the row says so.
- Every report has a total row and the true number of rows, whatever page is open.

## 3. Downloads (`99_m5_report_files.test.sql`)

- PDF, Excel and CSV need "Export data" (or the download permission of that one report), and the report itself.
- The file is made in the background from one reading of the data, so its rows, its total and its row count
  always agree. If a row is missing the file is not given out.
- It is made with the rights of the person who asked, checked when asked, when it is made, and each time
  the link is opened. Signing out before the file is ready stops it.
- The link works only for that person, only while signed in, and for 24 hours at most. Then the file is removed.
  It ends earlier when the person loses a right the file was made with, and a file with customers or
  typed words in it ends when any customer is removed: a name can stand in typed words too.
- Opening the link gives the browser an address in the store that works for one minute. In that minute it
  works for whoever holds it, so HomeDesk never shows it, mails it or keeps it.
- A stored file that belongs to no ready file is taken out after an hour.
- Each opening is in the audit trail with the report, the filters and the kind of file.
- A cell that starts with = + - or @ is written as text, also with the wide signs of other keyboards or behind
  marks nobody sees.
- In Excel, Indian grouping (12,34,567) is set for each amount by its size. Changing an amount in the file by
  hand keeps the old grouping.

## 4. Own reports (`99_m5_own_reports.test.sql`)

- A base (orders, bills, payments, customers, incentive lines), columns in any order, filters, a name.
- Shared with roles of the same company. A reader sees their own rows and columns, not the owner's.
- Only the person who made it changes or removes it.

## 5. Month-end statement (`99_m6_statement.test.sql`)

- One month of one location, or of all locations of one type for a person who may compare them.
- Every line is a figure of section 1 for those days. A line that opens a report has its number there.
- Pay Later owed is what was added at the location and not paid back there. The Pay Later report shows the
  whole company, because a customer has one balance.
- "What is left" is Money in, less incentives, promoter pay and driver pay. It is not profit, and the
  Super Admin can hide it. Files that hold it then stop opening.
- Without the right to incentives or driver pay at every location shown, those lines and "what is left" are
  not sent.
- Incentives, driver pay and what is owed are shown as they stand today.

## 6. The full company download (`99_m10_company_download.test.sql`)

- Only a Super Admin asks for it, on the page Subscription or from the Audit Trail, after giving the password
  again or a 6-digit code from an email. The same page is the only one left while a company is scheduled for
  removal.
- It holds every list of the company as its own CSV file, all photos and documents, a list of the counts, and a
  list of photos that were already missing. All lists are copied at one moment.
- `app.company_export_lists` says for every table of the database whether it goes in. **A new table needs a row
  there, and a new private file store a row in `app.company_export_stores`; a test fails without it.** Passwords,
  codes, device keys, open customer links, HomeDesk's own console, the Product ID and HomeDesk's subscription
  records never go in, also not as lines of the audit trail (`is_ours`). A kept copy of a whole record loses the
  columns that its own list leaves out.
- A photo or document that was removed is not in it, also while the store still has the file or the recycle bin can
  bring it back. What was typed in the calls and changes of a recurring order is left out once the customer's
  details are removed.
- Phone numbers are in it in full, also when the company hides them on the screens. Staff documents are in it.
- It is made by the same background run as every other file, and comes as numbered zips of about 180 MB. A run
  that is stopped goes on with the next zip. A zip with too few rows or photos is never given out.
- One at a time for a company, five in a day; one that failed does not count. Every Super Admin is told when it is asked for and when it is first
  opened. Each opened zip stands in the audit trail.
- The links follow the rules of section 3: that person only, 24 hours at most, and earlier when the person is no
  longer Super Admin or a customer is removed.

Measured on 26 Dec 2026 on a computer with a few processor cores (not the live site): 100,000 orders with their
history (1.9 million rows) and 4,000 photos (2.9 GB) became 17 zips in 115 seconds, with 386 MB of memory. The
copy in the database took 27 of them; it may take 240.

## 7. Measured with 100,000 orders

One company with 100,000 orders, bills and payments, asked for in a browser as the Owner on 26 Dec 2026, on
a computer with a few processor cores (not the live site). An own report with all 17 columns of the orders:

| File  | From the click until the file is saved | Size  | Highest memory of the server |
| ----- | -------------------------------------- | ----- | ---------------------------- |
| CSV   | 12 seconds                             | 21 MB | 351 MB                       |
| Excel | 9 seconds                              | 7 MB  | 456 MB                       |
| PDF   | 21 seconds                             | 12 MB | 554 MB                       |

Each file held all 100,001 rows and said so, and its total was equal to the bills in the database. The
report's page itself opened in under 2.5 seconds. Making a file may take 300 seconds. A file that would take
longer is refused with advice to choose a shorter period, and is never cut.
