# Mock traceability scenario

These files are copies of the workspace's development scenario, used by the
opt-in browser journey in `tests/09_journeys.py`:

- `MOCKUP_INATRACE.sql` — company, users, product, farmer, plot, facilities,
  purchase order, stock transaction and published label.
- `MOCKUP_INATRACE_PROCESSING.sql` — drying/roasting actions, processing orders,
  payment and customer order.
- `MOCKUP_INATRACE_PUBLIC.sql` — published and draft labels, feedback and the
  document rows referenced by the public page.

They come from the workspace `sql/` directory and are idempotent for their own
`Mock INATrace` records. They are development fixtures, not production data.

`--seed-journey` loads them into a disposable local dev stack. The test does not
remove them afterwards: use a stack you can discard, never a shared database.
