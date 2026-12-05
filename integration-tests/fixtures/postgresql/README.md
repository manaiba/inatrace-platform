# PostgreSQL scenario

`database.sql` was produced with `pg_dump --no-owner --no-privileges
--exclude-table-data=authenticationtoken --exclude-table-data=requestlog`
from the local synthetic video/roteiro database. It contains the schema and
the data needed by the backup/restore integrity test: a company, user,
farmer, plot, product, purchase, payment, processing and a published label.

The schema was created by the backend at the time of the recording. The test
starts a backend from the pinned image on top of it; migrations may apply if
the image is newer. Do not load this in production.
