# Win-back list and scorecards: the rules in plain words

Built in finish plan milestone M9 (decisions DL-6300 to DL-6399). The tests are named beside each part.

## 1. Who is on the win-back list (`99_m9_win_back.test.sql`)

- A customer is **lapsed** when the days since their last finished order have reached the company's number:
  60 at first, 7 to 730, set by the Owner in Settings, Win-back list. Days are the company's own days.
- One list over all workspaces, or one for each workspace when the Owner chooses that.
- The list is made once a day for each company, by the one every-minute job, just after midnight.
- **Once for each lapse.** A lapse is a customer, a workspace (or none) and the day of the last finished order.
  Made twice, the list has the customer once. An answered call does not come back for the same lapse.
- **Never on it**: a customer with an order in progress, a customer with a running recurring order, a customer
  with a flag that means "do not contact", and a customer who was joined into another record or removed.
- **It leaves by itself** when a new order is entered, a recurring order starts, or a "do not contact" flag is
  put on the customer. It is gone from the screens at once; the next daily run closes the call. The same when
  two records of one customer are joined and the other one ordered later.
- The "do not contact" flag is about this list, recurring orders, what next steps suggest (docs/next-steps.md), the
  reminder of points about to end and the message about a voucher that was given (DL-6428). A call about a complaint or a next step
  that a person planned stays on the Follow-up list.
- A new number of days, or one list or several, counts for customers who lapse from then on. A call that is on
  the list already stays, and nobody is listed twice because of the change.
- The call belongs to the location of the last finished order. When that location is closed, to the customer's
  own location; when that is closed too, nobody is listed.

## 2. Who sees it and what it shows

- People who may work follow-up calls at that location: the order board or "Import and assign leads" there, or
  "Work leads (own)" there.
- Being named as the caller is not enough: who moved away, or for whom the location is switched off, sees
  nothing, and the next daily run names nobody.
- It shows the last order, how many orders, what they spent and who should call. Orders count at the locations
  the reader may see. The amount shows only at locations where the reader may see money.
- **Who should call**: the person who took the last order, while they work there and work leads. Otherwise
  nobody is named and anyone who works the list may call. A person who assigns leads can change it.
- **Results**: ordered (opens First entry), call later, no answer, not reachable, not interested, wrong number.
- A call with a time (call later, no answer) is on the Follow-up list on its day too. A lapse nobody has called
  yet is on the Win-back list only, so that hundreds of them never hide the calls of today. The Follow-up list says how
  many wait there and links to them.

## 3. Who came back (report "Win-back list")

- **Came back**: the first finished order after a call, when it was finished within 60 days after that call.
  In a list for each workspace, an order of that workspace. One lapse counts once.
- **Spent**: the bills of that one order, the same figure as recorded sales.
- With calls on two lapses (after a change from one list to several, or back) an order counts for the last call
  before it, so it never counts twice.
- **At a location the reader may not see** an order, a recurring order or a later lapse gives no reason. The call
  leaves the list, its page and the report read only "Closed", and "Came back" is empty there. The record itself and
  the activity log hold only "closed" too: the reason is worked out for each reader when they look.
- An answer that a person gave stays as it was given, for every reader. Only orders at locations the reader may see
  count as came back. So a row does not tell that a customer ordered elsewhere later. One exception: when the person
  who called entered the order for another location from that call, their answer "Ordered" stays. The report says
  which orders count.
- A call that is still open shows its last answer in the report until the daily run closes it.
- A recurring order that ended or was paused after the call was closed gives no reason any more: "Closed".
- A customer with a "do not contact" flag is not in the report, not among the finished calls, and the page of
  their call gives no number, also when the flag was set after the call.
- A customer who comes back without a call, or later than 60 days, is not counted.

## 4. Scorecards (`99_m9_scorecards.test.sql`)

A card is for one person at one location, for one day, one week (Monday to Sunday) or one month.

| Number                 | How it is made                                                                                                                |
| ---------------------- | ----------------------------------------------------------------------------------------------------------------------------- |
| Orders delivered       | Completed orders this person drove, on the day they were completed                                                            |
| Driver rating          | The average of the driver stars customers gave in the period                                                                  |
| Driver score, 0 to 100 | Deliveries compared with the driver who delivered most at the location, and the rating out of 5, each by the company's weight |
| Orders finished        | Completed orders this person worked on or drove                                                                               |
| Average rating         | The stars for the driver when they drove, the stars for the service when they did the work                                    |
| Days cash was overdue  | Days on which HomeDesk told the person their cash is overdue, at the location where they last collected before it             |
| Orders taken           | Orders this person entered, without cancelled orders and repeat visits                                                        |
| Sent out on time       | Orders this person sent out without a late alert "not sent out in time" before (Settings, Late orders)                        |
| Leads converted        | Leads of this person that became an order, while that order is not cancelled                                                  |
| Sales credited         | Recorded sales of the completed orders this person took                                                                       |

- **Fewer than five ratings**: "not enough ratings". No average, no score and no place.
- A person who may not see ratings reads their own averages and driver score for a month that is over; for any
  other time the card says "Shown later". Otherwise the stars of one customer could be worked out.
- The weights of the driver score always add up to 100 and start at 50 and 50.
- The driver score is a whole number.
- People with no work in the period are left out. A rating alone is not work.
- Every number opens the orders behind it. The list holds the same orders that were counted, and shows only those
  the reader may open; it says how many others there are.
- Overdue days start with the first alert HomeDesk sent. There is no record from before that, and the page says so.

## 5. Who sees a scorecard

- Everyone sees their own card, with their own place.
- People with "View reports" see the cards of the locations where they have it.
- Ratings of others follow the company's rule on who sees ratings; without it a manager sees no rating and no score.
- Sales credited to others, and the days others were overdue, need "View money reports". A person's own show unless Money is switched off for
  them at that location.
- **Leaderboard**: off at first. The Owner switches it on. Then staff see the first five names at their own
  location for orders finished, orders taken and leads converted. No cash, pay, sales or customers. The board of
  the driver score shows only to people who may see ratings there.
  While it is off the page and the database answer nothing, to everybody.
- People who have left are not on the leaderboard.
