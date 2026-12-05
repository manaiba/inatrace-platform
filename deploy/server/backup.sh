#!/bin/bash
# Dumps the database and archives the uploads into backups/, as
# <time>-db.sql.gz and <time>-storage.tar.gz, then removes those older than
# INATRACE_BACKUP_DAYS days (from .env, default 7): the one just made always
# stays. Run it here, next to compose.yaml, with the stack up:
#
#   ./backup.sh
#   ./backup.sh --scheduled   what cron runs (INATRACE_BACKUP_SCHEDULE): with the stack
#                             down, it skips, rather than fail every time
#
# MySQL and PostgreSQL are both supported; INATRACE_DATABASE chooses the
# service and the dump command (mysql when unset). Every phase is checked
# explicitly: a failed dump or archive publishes nothing, and the two files
# appear in an order that never leaves a listed half pair.
#
# The copies stay on this server: copying them elsewhere is up to you.
set -euo pipefail
cd "$(dirname "$0")"

fail() {
    echo "backup: $*" >&2
    exit 1
}

days=$(sed -n 's/^INATRACE_BACKUP_DAYS=//p' .env 2>/dev/null | tail -n 1)
days=${days:-7}
case $days in
    ''|*[!0-9]*|0) fail "INATRACE_BACKUP_DAYS must be a number of days, 1 or more" ;;
esac
stamp=$(date -u +%Y%m%dT%H%M%SZ)
engine=$(sed -n 's/^INATRACE_DATABASE=//p' .env 2>/dev/null | tail -n 1)
engine=${engine:-mysql}
case "$engine" in
    mysql) db_service=mysql ;;
    postgresql) db_service=postgres ;;
    *) fail "unknown database engine '$engine' in INATRACE_DATABASE" ;;
esac
mkdir -p backups
[ "${1:-}" = --scheduled ] && echo "backup: scheduled, $(date -u '+%Y-%m-%d %H:%M UTC')"
if [ -z "$(docker compose ps -q --status running "$db_service" 2>/dev/null)" ]; then
    echo "backup: $db_service is not running (inatrace deploy up starts it)"
    [ "${1:-}" = --scheduled ] && exit 0
    exit 1
fi

tmp=$(mktemp -d "backups/.backup.XXXXXX")
trap 'rm -rf "$tmp"' EXIT

echo "backup: database ($engine) -> backups/$stamp-db.sql.gz"
if [ "$engine" = postgresql ]; then
    docker compose exec -T postgres sh -c \
        'exec pg_dump -U "$POSTGRES_USER" -d "$POSTGRES_DB" --no-owner --no-privileges' \
        > "$tmp/db.sql" ||
        fail "the database dump failed; nothing was published"
else
    docker compose exec -T -u mysql mysql sh -c \
        'exec mysqldump -uroot -p"$MYSQL_ROOT_PASSWORD" --single-transaction --routines --triggers --databases inatrace' \
        > "$tmp/db.sql" ||
        fail "the database dump failed; nothing was published"
fi
{
    printf '%s\n' "-- INATRACE_DATABASE=$engine"
    cat "$tmp/db.sql"
} | gzip -c > "$tmp/db.sql.gz" ||
    fail "compressing the database dump failed; nothing was published"
gzip -t "$tmp/db.sql.gz" ||
    fail "the database dump is not valid gzip; nothing was published"

echo "backup: uploads -> backups/$stamp-storage.tar.gz"
docker compose run --rm -T --no-deps tools tar -C /data/storage -czf - . \
    > "$tmp/storage.tar.gz" ||
    fail "archiving the uploads failed; nothing was published"
gzip -t "$tmp/storage.tar.gz" ||
    fail "the uploads archive is not valid gzip; nothing was published"
tar -tzf "$tmp/storage.tar.gz" > /dev/null 2>&1 ||
    fail "the uploads archive is not a readable tar; nothing was published"

# Publish the uploads first and the database last: restore.sh and `backup
# list` find a backup by its -db.sql.gz, so a process killed between the two
# moves leaves no listed half pair.
mv "$tmp/storage.tar.gz" "backups/$stamp-storage.tar.gz"
mv "$tmp/db.sql.gz" "backups/$stamp-db.sql.gz"

# Names start with their time, so older is smaller as text.
cutoff=$(date -u -d "@$(( $(date +%s) - days * 86400 ))" +%Y%m%dT%H%M%SZ)
ls -1 backups | awk -v cutoff="$cutoff" '/-(db\.sql|storage\.tar)\.gz$/ && substr($0, 1, 16) < cutoff' |
    while read -r old; do
        echo "backup: removing backups/$old (older than $days days)"
        rm -f "backups/$old"
    done
echo "backup: done, $stamp"
