#!/bin/bash
# Puts a backup back: the database and the uploads as they were at <time>,
# replacing what is there now. Run it here, next to compose.yaml:
#
#   ./restore.sh                 list the backups
#   ./restore.sh <time>          restore one, e.g. 20261008T120000Z
#
# MySQL and PostgreSQL are both supported; INATRACE_DATABASE chooses the
# service and the load command (mysql when unset). Both archives are
# validated and the engine is checked before the backend is stopped or
# anything is replaced. The uploads are extracted beside the live ones and
# only then moved into place; a later failure names the phase that failed and
# leaves the backend stopped instead of printing "done".
set -euo pipefail
cd "$(dirname "$0")"

fail() {
    echo "restore: $*" >&2
    exit 1
}

if [ $# -eq 0 ]; then
    echo "Backups (restore one with ./restore.sh <time>):"
    ls -1 backups/*-db.sql.gz 2>/dev/null | sed 's|backups/||; s|-db.sql.gz||' || echo "  none"
    exit 0
fi
stamp=$1
db="backups/$stamp-db.sql.gz"
storage="backups/$stamp-storage.tar.gz"
for f in "$db" "$storage"; do
    [ -f "$f" ] || fail "$f not found (./restore.sh lists them)"
done

engine=$(sed -n 's/^INATRACE_DATABASE=//p' .env 2>/dev/null | tail -n 1)
engine=${engine:-mysql}
case "$engine" in
    mysql) db_service=mysql ;;
    postgresql) db_service=postgres ;;
    *) fail "unknown database engine '$engine' in INATRACE_DATABASE" ;;
esac

# Nothing below this line may run on an archive that cannot be read back.
gzip -t "$db" 2>/dev/null || fail "the database archive $db is not valid gzip; nothing was changed"
tar -tzf "$storage" > /dev/null 2>&1 ||
    fail "the uploads archive $storage is not a readable tar.gz; nothing was changed"
header=$(gzip -cd "$db" | sed -n '1p')
case "$header" in
    '-- INATRACE_DATABASE=mysql') backup_engine=mysql ;;
    '-- INATRACE_DATABASE=postgresql') backup_engine=postgresql ;;
    '-- INATRACE_DATABASE='*) fail "unknown backup database engine" ;;
    *) backup_engine=mysql ;; # backups created before engine selection
esac
if [ "$engine" != "$backup_engine" ]; then
    fail "backup uses $backup_engine but this instance uses $engine"
fi

echo "restore: stopping the backend"
docker compose stop backend || fail "stopping the backend failed; nothing was changed"
docker compose up -d --wait "$db_service" ||
    fail "$db_service did not start; the backend stays stopped"

sql=$(mktemp "${TMPDIR:-/tmp}/inatrace-restore.XXXXXX")
trap 'rm -f "$sql"' EXIT
gunzip -c "$db" > "$sql" ||
    fail "decompressing $db failed; the database was not changed (the backend stays stopped)"

echo "restore: database ($engine) <- $db"
if [ "$engine" = postgresql ]; then
    docker compose exec -T postgres sh -c '
        psql -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d postgres \
            -c "DROP DATABASE IF EXISTS inatrace WITH (FORCE)" \
            -c "CREATE DATABASE inatrace"' ||
        fail "preparing the PostgreSQL database failed; the backend stays stopped"
    docker compose exec -T postgres sh -c \
        'exec psql -q -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d inatrace' < "$sql" ||
        fail "loading the database failed; it may be incomplete and the backend stays stopped (restore.sh $stamp retries)"
else
    docker compose exec -T -u mysql mysql sh -c '
        mysql -uroot -p"$MYSQL_ROOT_PASSWORD" -e "DROP DATABASE IF EXISTS inatrace" &&
        exec mysql -uroot -p"$MYSQL_ROOT_PASSWORD"' < "$sql" ||
        fail "loading the database failed; it may be incomplete and the backend stays stopped (restore.sh $stamp retries)"
fi

echo "restore: uploads <- $storage"
docker compose run --rm -T --no-deps tools sh -c '
    set -eu
    rm -rf /data/storage/.restore && mkdir -p /data/storage/.restore
    tar -C /data/storage/.restore -xzf -
    find /data/storage -mindepth 1 -maxdepth 1 ! -name .restore -exec rm -rf {} +
    find /data/storage/.restore -mindepth 1 -maxdepth 1 -exec mv {} /data/storage/ \;
    rmdir /data/storage/.restore' < "$storage" ||
    fail "replacing the uploads failed; the database was restored and the uploads may be partial (the backend stays stopped)"

echo "restore: starting the backend"
docker compose up -d backend || fail "the backend did not start; the database and uploads are restored"
echo "restore: done, $stamp"
