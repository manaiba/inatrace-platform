# Backup and restore fixtures

These are synthetic development scenarios, used only by the disposable
MySQL and PostgreSQL stacks in `test_backup_restore.py`.

## MySQL

`mysql/seed.sql`, `processing.sql` and `public.sql` are copies of the
workspace `sql/MOCKUP_INATRACE*.sql` files. They create the mock company,
users, value chain, farmer, plot, product, purchase, payment, processing and
the published/draft labels.

## PostgreSQL

`postgresql/database.sql` is a sanitized `pg_dump` of a local PostgreSQL
scenario equivalent to the manual 3.0 traceability run: the Demo Coffee
company, user, farmer, plot, product, purchase, payment, processing and a
published label. Authentication tokens, request logs and analytics were
excluded. It is schema and data only; it is not a production dump.

## Storage

`storage/IMAGE/mock-logo-serra-azul-2026` and
`storage/GENERAL/mock-quality-report-serra-azul-2026` are the two files
referenced by the MySQL public-label scenario. They were produced by the
workspace `scripts/load-mockup-assets.sh`.
