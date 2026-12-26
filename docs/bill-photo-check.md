# Bill photo check

Compares the amount a person typed with the total printed on the bill photo they attached (DL-5740).
It runs only for a company whose Super Admin has switched it on in Settings > Orders ("Photos of the bill"). The switch
(tenant_settings.is_bill_photo_check_on) is off for every company at the start, and nothing of the reader is loaded while it is off (DL-5741).

When it is on: a photo added to an order with exactly one bill is compared with that bill. A PDF is not read. With no bill yet, or
several, nothing is compared. The answer stands beside the photo, for those who may see the bill's money. A photo
that differs when it is added also puts the order on "Bills to check" (Money, Balance due) until the office has looked.

## Rules

1. Three answers only: matches, differs, could not read.
2. "Matches" and "differs" need proof from the bill itself: its lines add up to the total, the amount in words says it, or cash
   less change gives it. Without that, two separate looks at the figure must agree and a currency sign must be in sight. Anything else is "could not read".
3. It stops after 12 seconds with "could not read". Saving never waits for it.
4. Whether the typed bill number was found is a help for the person. It never changes the answer.
5. The photo is read in the person's own browser and is sent nowhere to be read. The reader's files come from HomeDesk's
   own address (public/bill-reader) and are loaded only when a photo is checked: about 4.5 MB, once.
6. The answer comes from the person's browser, so the server treats it as a hint. It never refuses, pays or closes anything.
   The typed amount always counts, and the screens say that a photo can be misread.
7. The answer beside a photo compares what was read with the bill as it stands now. A corrected bill changes it at once, and
   "The office has looked at it" goes when the bill gets another amount.
8. "Bills to check" keeps the answer from when the photo was added. A bill corrected later stays on it until the office presses
   "I have checked it", and a correction alone puts no order on it.

## Where it is

| Part                             | File                                   |
| -------------------------------- | -------------------------------------- |
| Time limit and the three answers | src/modules/money/bill-photo/check.ts  |
| Making the photo readable        | src/modules/money/bill-photo/photo.ts  |
| Running the reader               | src/modules/money/bill-photo/reader.ts |
| From words to a proven total     | src/modules/money/bill-photo/parse.ts  |

## What was measured (26 Dec 2026)

Made-up bills, drawn by computer with shadows, folds, tilt, blur and dim light:

- 30 bills the reader had never seen: 30 of 30 totals right.
- 270 bills in nine sets: 264 right, 6 "could not read", none wrong.
- 16,552 wrong amounts typed against those bills: none was called a match.
- Slowest at a quarter of the test computer's speed: 9.5 seconds, first download not counted.

Not proven: real paper, a real phone's camera and speed, handwritten bills, bills not in English.

## Licences

| File in public/bill-reader/7.0.0 | From                                                                                     | Licence                                                             |
| -------------------------------- | ---------------------------------------------------------------------------------------- | ------------------------------------------------------------------- |
| worker.min.js                    | npm tesseract.js 7.0.0                                                                   | Apache 2.0 (parts MIT and BSD, listed in worker.min.js.LICENSE.txt) |
| tesseract-core-simd-lstm.wasm.js | npm tesseract.js-core 7.0.0                                                              | Apache 2.0                                                          |
| eng.traineddata.gz               | npm @tesseract.js-data/eng 1.0.0, 4.0.0_best_int (made from tesseract-ocr/tessdata_best) | package MIT, data Apache 2.0                                        |

SHA-256 of eng.traineddata.gz: 45b4cb346724ac1774f1c36f42f182b887bcdb28ebe63e6fff90ac41f3fcff91

To take a newer version: raise tesseract.js in package.json, copy the two scripts from node_modules into a new folder named
after the version, change FILES in reader.ts, and run a set of bill photos again. A unit test fails while they differ.
