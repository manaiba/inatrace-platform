# Backup and restore integrity tests

The real `backup.sh` and `restore.sh` (the ones `deploy/server/` installs) against
disposable MySQL and PostgreSQL stacks and a real backend. Each engine gets the same
treatment: the database dump and the uploads archive are taken, the data is changed, the
pair is restored, and the database rows and file bytes are compared exactly. The same suite
also proves that a corrupt, truncated or half pair changes nothing.

The scripts are not mocked. What the tests replace is the target: they copy the engine's
deployment files into a run-owned directory, write a fake `.env`, and add a
`compose.override.yaml` that keeps Caddy and the frontend out and publishes the backend on
`127.0.0.1` only. Every test checks that target before the first phase: a project that does
not use the `inatrace-backup-test-` prefix, a missing ownership marker, an external or
foreign volume, a bind mount outside the run directory, a port on all interfaces, a
privileged container or an unpinned image is refused before the backend stops, the database
is dropped or the uploads are replaced.

## Scenarios

- **MySQL** starts from the workspace mock SQL: the Mock INATrace company, users, value
  chain, farmer, plot, product, purchase, payment, processing and the published and draft
  labels.
- **PostgreSQL** starts from a sanitized `pg_dump` of the local synthetic 3.0 traceability
  scenario: the Demo Coffee company, user, farmer, plot, product, purchase, payment,
  processing and a published label. Authentication tokens and request logs are excluded.

## How to run

```
# The guard needs no Docker and runs in the ordinary suite.
uv run pytest

# Only the scripts and the guard:
uv run pytest inatrace/tests/test_backup_scripts.py integration-tests/test_guard.py

# MySQL and PostgreSQL real stacks. Each creates and removes its own Compose project and
# volumes. The backend image must support the selected engine.
INATRACE_BACKUP_TEST=1 uv run --group smoke pytest integration-tests/test_backup_restore.py

# The same, keeping the image manifest as evidence (in addition to the run directory):
INATRACE_BACKUP_TEST=1 INATRACE_BACKUP_EVIDENCE=/tmp/backup-evidence \
  uv run --group smoke pytest integration-tests/test_backup_restore.py
```

Without `INATRACE_BACKUP_TEST=1` the real-stack classes skip themselves with that reason.
The images come from `INATRACE_BACKUP_BACKEND_IMAGE`/`_VERSION` and
`INATRACE_BACKUP_FRONTEND_IMAGE`/`_VERSION`, defaulting to the `-dev:edge` images the
workspace uses. Pin them to the revisions under test when the result has to be recorded.

## What it covers

| Test | Assertion |
|---|---|
| Quiesced backup and restore | Company name, row counts for the representative tables, migration version and the uploads' sha256 return exactly; a post-backup company write, a post-backup feedback row and an extra upload disappear |
| After the restore | The public label answers, a fresh anonymous feedback write succeeds, and the uploaded document bytes are unchanged |
| Truncated database archive | Nonzero exit, no success message, the backend stays up and the mutation stays |
| Corrupt uploads archive | Same, before the database is imported |
| Missing half of the pair | Same, before the backend is stopped |

Boot takes about 30 seconds per engine and the four real-stack tests about two minutes
together, after the images are present. The stack is removed (`docker compose down -v`) even
when a test fails.

## Consistency limit

The acceptance is a **quiesced** backup. `backup.sh` dumps the database and then archives the
uploads; nothing in either script stops a writer between those two phases, so a write that
lands between them can leave a database row without its bytes. That is why this suite stops
the writers before the backup and why the deployment documentation describes a backup as
restorable when the application is not writing. An online, coordinated backup is a separate
extension and is not claimed here.

`backup.sh` checks every phase and publishes nothing unless both files are complete and
readable. `restore.sh` validates both archives and the database engine before its first
destructive phase, extracts the uploads beside the live ones before replacing them, and stops
at the first failing phase naming it. It does not claim a transactional rollback of an
already replaced database: when loading or extracting fails it leaves the backend stopped and
says which phase completed.
