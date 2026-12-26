# Tier C review card: photos on the public booking page (P22-M10)

Decision DL-6420. No existing record is changed or removed. The switch is off for every branch at first, so nothing
changes for customers until a branch turns it on. Turning it off closes the door at once.

```
TC-P22M10-02  ·  A customer can add photos to a booking request
Area: public booking page, /api/b/…/photo, booking_photo_start and
booking_photo_saved (migration 20270106000600, DL-6420)

What changes
A branch can switch on "Customers can add photos" for its booking link.
A customer who confirmed their mobile number with a code can then add
up to 3 photos to the request they send, for example of a prescription.
The page says before that who will see them.

The rules
- Pictures only, checked on the server, at most 4 MB each.
- The place and the phone a photo was taken with are removed.
- At most 3 photos per request, 40 an hour from one internet address,
  300 a day for one link.
- Kept in the private store. Only people who may open the order see
  them, through a link that ends.
- When the request is cancelled as a lead or before any work on it,
  the customer's photos are deleted. Files added by the staff stay.

What could go wrong
A customer can send a photo that is unwanted or very personal. Whoever
may open the order will see it. A branch that does not want this keeps
the switch off. Photos of accepted orders stay with the order and take
up storage.

Recommendation: Approve. It stays off until a branch switches it on.
```
