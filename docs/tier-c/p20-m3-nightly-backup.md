# Tier C card: a nightly copy outside the database company (finish plan M1)

## TC-P20M3-01 · Nightly encrypted backup of the database and photos

**What changes:** every night after 2 AM India time HomeDesk copies the whole database, and every new photo or document, to a private store in Mumbai with another company than the one that runs the database. Each file is locked with the owner's backup password before it leaves the server. Nightly copies are kept for 30 days. A failed or missed night sends an alert.

**What could go wrong:** the owner loses the password, and then no backup can ever be opened, by anybody. The store's bill grows with photos. A copy that is never tried may not work, so one practice restore into an empty copy, with every count compared, is part of this change.

**Who can use it:** only the server writes copies. No signed-in or signed-out person can read them, their list or the settings. Restoring needs the files and the password, and refuses to run on a database that is not empty.

**What it does not do:** it never changes, moves or deletes a row or a photo of the live product. It adds two tables of its own.

**Recommendation:** Approve.
