# StageTrack

An order's progress through the stages its department defines. Because every client names and orders their own stages, this component renders whatever it is given and has no opinion about what the steps are called.

## You provide

`stages` — `{ label, state, meta }` in the department's own order, with exactly one `current`. `meta` is the timestamp or the person, in mono.

## Rules

- Horizontal in an order's detail header, up to six stages. Vertical in a side panel and on the driver's phone, where it doubles as the history.
- `done` is a filled `brand` disc with a check, `current` is a ringed outline, `todo` is a numbered outline — shape carries the state before colour does.
- Never invent a stage to make the track look even. Four stages is a complete track if the department has four.
- Payment is a stage only when the client collects at a stage boundary. Otherwise it belongs in the payment panel, not here.
