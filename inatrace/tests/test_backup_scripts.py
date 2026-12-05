import gzip
import io
import json
import os
import shutil
import stat
import subprocess
import tarfile
import tempfile
import unittest
from pathlib import Path

SERVER = Path(__file__).resolve().parents[2] / "deploy" / "server"

# A stand-in for `docker compose` that records every call and can be told to
# fail one phase at a time. The shell scripts are the subject here: mocking
# them from Python would test the mock instead of their exit-status handling.
SHIM = r'''#!/usr/bin/env python3
import json
import os
import sys

args = sys.argv[1:]
with open(os.environ["FAKE_DOCKER_LOG"], "a") as opened:
    opened.write(json.dumps(args) + "\n")


def status(name):
    return int(os.environ.get("FAKE_" + name + "_STATUS", "0"))


def emit(name):
    source = os.environ.get("FAKE_" + name + "_SOURCE")
    if source:
        with open(source, "rb") as opened:
            sys.stdout.buffer.write(opened.read())
    else:
        sys.stdout.write("-- fake\n")
    sys.stdout.buffer.flush()


if not args or args[0] != "compose":
    sys.exit("unexpected docker command: " + " ".join(args))
compose = [arg for arg in args[1:] if not arg.startswith("-")]
command = compose[0] if compose else ""
joined = " ".join(args)

if command == "ps":
    if os.environ.get("FAKE_DB_DOWN") == "1":
        sys.exit(0)
    print("fake-container")
elif command == "exec":
    if "mysqldump" in joined or "pg_dump" in joined:
        sys.exit(status("DUMP")) if status("DUMP") else emit("DUMP")
    elif "psql" in joined and "-d postgres" in joined:
        sys.exit(status("PREPARE"))
    elif "psql" in joined or "mysql" in joined:
        sys.stdin.buffer.read()
        sys.exit(status("IMPORT"))
    else:
        sys.exit("unexpected exec: " + joined)
elif command == "run":
    if "-czf" in joined:
        sys.exit(status("ARCHIVE")) if status("ARCHIVE") else emit("ARCHIVE")
    elif "-xzf" in joined:
        sys.stdin.buffer.read()
        sys.exit(status("EXTRACT"))
    else:
        sys.exit("unexpected run: " + joined)
elif command == "stop":
    sys.exit(status("STOP"))
elif command == "up":
    sys.exit(status("DB_UP") if "--wait" in args else status("BACKEND_UP"))
else:
    sys.exit("unexpected compose command: " + joined)
'''


def tarball(entries: dict[str, bytes]) -> bytes:
    buffer = io.BytesIO()
    with tarfile.open(fileobj=buffer, mode="w:gz") as archive:
        for name, content in entries.items():
            info = tarfile.TarInfo(name)
            info.size = len(content)
            archive.addfile(info, io.BytesIO(content))
    return buffer.getvalue()


class ScriptsTest(unittest.TestCase):
    """backup.sh and restore.sh with a `docker compose` shim, for both engines."""

    def setUp(self):
        self.addCleanup(self.cleanup)
        self.folder = Path(tempfile.mkdtemp(prefix="inatrace-scripts-"))
        self.server = self.folder / "server"
        self.bin = self.folder / "bin"
        self.server.mkdir()
        self.bin.mkdir()
        for name in ("backup.sh", "restore.sh"):
            shutil.copy(SERVER / name, self.server / name)
        shim = self.bin / "docker"
        shim.write_text(SHIM)
        shim.chmod(shim.stat().st_mode | stat.S_IXUSR)
        self.log = self.folder / "docker.log"
        self.log.write_text("")
        self.dump = self.folder / "dump.sql"
        self.dump.write_text("SELECT 1;\n")
        self.archive = self.folder / "storage.tar.gz"
        self.archive.write_bytes(tarball({"documents/known.txt": b"exact bytes"}))
        (self.server / "backups").mkdir()
        self.write_env("mysql")
        self.env = {
            **os.environ,
            "PATH": f"{self.bin}:{os.environ['PATH']}",
            "FAKE_DOCKER_LOG": str(self.log),
            "FAKE_DUMP_SOURCE": str(self.dump),
            "FAKE_ARCHIVE_SOURCE": str(self.archive),
        }

    def cleanup(self):
        shutil.rmtree(self.folder, ignore_errors=True)

    def write_env(self, engine: str, days: int = 7) -> None:
        (self.server / ".env").write_text(
            f"INATRACE_DATABASE={engine}\nINATRACE_BACKUP_DAYS={days}\n")

    def run_backup(self, *args: str, **env: str) -> subprocess.CompletedProcess:
        return subprocess.run(["bash", "backup.sh", *args], cwd=self.server,
                              env={**self.env, **env}, capture_output=True, text=True)

    def run_restore(self, stamp: str, **env: str) -> subprocess.CompletedProcess:
        return subprocess.run(["bash", "restore.sh", stamp], cwd=self.server,
                              env={**self.env, **env}, capture_output=True, text=True)

    def commands(self) -> list[list[str]]:
        return [json.loads(line) for line in self.log.read_text().splitlines() if line.strip()]

    def join(self, command: list[str]) -> str:
        return " ".join(command)

    def backup_files(self) -> list[Path]:
        return sorted((self.server / "backups").glob("*-*.gz"))

    def make_backup(self, stamp: str, header: str = "-- INATRACE_DATABASE=mysql\nSELECT 1;\n",
                    storage: bytes | None = None) -> None:
        folder = self.server / "backups"
        with gzip.open(folder / f"{stamp}-db.sql.gz", "wt") as opened:
            opened.write(header)
        (folder / f"{stamp}-storage.tar.gz").write_bytes(storage or self.archive.read_bytes())

    # --- backup -------------------------------------------------------------------------

    def test_backup_mysql_success(self):
        result = self.run_backup()
        self.assertEqual(result.returncode, 0, result.stderr)
        files = self.backup_files()
        self.assertEqual(2, len(files), files)
        database = next(path for path in files if path.name.endswith("-db.sql.gz"))
        storage = next(path for path in files if path.name.endswith("-storage.tar.gz"))
        with gzip.open(database, "rt") as opened:
            self.assertEqual("-- INATRACE_DATABASE=mysql\n", opened.readline())
        with tarfile.open(storage) as opened:
            self.assertIn("documents/known.txt", opened.getnames())
        self.assertTrue(any("mysqldump" in self.join(command) for command in self.commands()))
        self.assertFalse(list((self.server / "backups").glob(".backup.*")))
        self.assertIn("backup: done", result.stdout)

    def test_backup_postgresql_success(self):
        self.write_env("postgresql")
        result = self.run_backup()
        self.assertEqual(result.returncode, 0, result.stderr)
        database = next(path for path in self.backup_files() if path.name.endswith("-db.sql.gz"))
        with gzip.open(database, "rt") as opened:
            self.assertEqual("-- INATRACE_DATABASE=postgresql\n", opened.readline())
        commands = [self.join(command) for command in self.commands()]
        self.assertTrue(any("pg_dump" in command for command in commands), commands)
        self.assertFalse(any("mysqldump" in command for command in commands), commands)

    def test_backup_dump_failure_publishes_nothing(self):
        result = self.run_backup(FAKE_DUMP_STATUS="1")
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual([], self.backup_files())
        self.assertIn("database dump failed", result.stderr)

    def test_backup_archive_failure_publishes_nothing(self):
        result = self.run_backup(FAKE_ARCHIVE_STATUS="1")
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual([], self.backup_files())
        self.assertIn("archiving the uploads failed", result.stderr)

    def test_backup_scheduled_skips_when_database_is_down(self):
        result = self.run_backup("--scheduled", FAKE_DB_DOWN="1")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual([], self.backup_files())
        self.assertIn("is not running", result.stdout)

    def test_backup_without_scheduled_fails_when_database_is_down(self):
        result = self.run_backup(FAKE_DB_DOWN="1")
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual([], self.backup_files())

    def test_backup_removes_only_old_backups(self):
        old = self.server / "backups" / "20200101T000000Z-db.sql.gz"
        old.write_bytes(b"old")
        old_storage = self.server / "backups" / "20200101T000000Z-storage.tar.gz"
        old_storage.write_bytes(b"old")
        result = self.run_backup()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertFalse(old.exists())
        self.assertFalse(old_storage.exists())
        self.assertEqual(2, len(self.backup_files()))

    def test_backup_unknown_engine_changes_nothing(self):
        self.write_env("postgres")
        result = self.run_backup()
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual([], self.backup_files())
        self.assertEqual([], self.commands())

    def test_backup_rejects_invalid_days(self):
        self.write_env("mysql", days=0)
        result = self.run_backup()
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual([], self.commands())

    # --- restore ------------------------------------------------------------------------

    def test_restore_mysql_success(self):
        self.make_backup("20261205T120000Z")
        result = self.run_restore("20261205T120000Z")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("restore: done", result.stdout)
        commands = [self.join(command) for command in self.commands()]
        stop = next(i for i, command in enumerate(commands) if command.startswith("compose stop backend"))
        database = next(i for i, command in enumerate(commands) if "mysql -uroot" in command)
        uploads = next(i for i, command in enumerate(commands) if "-xzf" in command)
        backend = next(i for i, command in enumerate(commands) if command.startswith("compose up -d backend"))
        self.assertLess(stop, database)
        self.assertLess(database, uploads)
        self.assertLess(uploads, backend)

    def test_restore_postgresql_success(self):
        self.write_env("postgresql")
        self.make_backup("20261205T120000Z", "-- INATRACE_DATABASE=postgresql\nSELECT 1;\n")
        result = self.run_restore("20261205T120000Z")
        self.assertEqual(result.returncode, 0, result.stderr)
        commands = [self.join(command) for command in self.commands()]
        self.assertTrue(any("--wait postgres" in command for command in commands), commands)
        self.assertTrue(any("-d postgres" in command for command in commands), commands)
        self.assertTrue(any("-d inatrace" in command for command in commands), commands)
        self.assertFalse(any("mysql -uroot" in command for command in commands), commands)

    def test_restore_old_backup_without_header_uses_mysql(self):
        self.make_backup("20261205T120000Z", "SELECT 1;\n")
        result = self.run_restore("20261205T120000Z")
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_restore_invalid_database_archive_changes_nothing(self):
        folder = self.server / "backups"
        (folder / "20261205T120000Z-db.sql.gz").write_bytes(b"not gzip")
        (folder / "20261205T120000Z-storage.tar.gz").write_bytes(self.archive.read_bytes())
        result = self.run_restore("20261205T120000Z")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("not valid gzip", result.stderr)
        self.assertIn("nothing was changed", result.stderr)
        self.assertEqual([], self.commands())
        self.assertNotIn("stopping the backend", result.stdout)

    def test_restore_invalid_uploads_archive_changes_nothing(self):
        self.make_backup("20261205T120000Z")
        (self.server / "backups" / "20261205T120000Z-storage.tar.gz").write_bytes(b"not a tar")
        result = self.run_restore("20261205T120000Z")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("not a readable tar.gz", result.stderr)
        self.assertIn("nothing was changed", result.stderr)
        self.assertEqual([], self.commands())

    def test_restore_missing_half_changes_nothing(self):
        self.make_backup("20261205T120000Z")
        (self.server / "backups" / "20261205T120000Z-storage.tar.gz").unlink()
        result = self.run_restore("20261205T120000Z")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("not found", result.stderr)
        self.assertEqual([], self.commands())

    def test_restore_rejects_wrong_engine_before_docker(self):
        self.write_env("postgresql")
        self.make_backup("20261205T120000Z", "-- INATRACE_DATABASE=mysql\nSELECT 1;\n")
        result = self.run_restore("20261205T120000Z")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("backup uses mysql but this instance uses postgresql", result.stderr)
        self.assertEqual([], self.commands())

    def test_restore_database_start_failure_leaves_backend_stopped(self):
        self.make_backup("20261205T120000Z")
        result = self.run_restore("20261205T120000Z", FAKE_DB_UP_STATUS="1")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("did not start", result.stderr)
        commands = [self.join(command) for command in self.commands()]
        self.assertTrue(any(command.startswith("compose stop backend") for command in commands))
        self.assertFalse(any("DROP DATABASE" in command for command in commands))
        self.assertFalse(any("-xzf" in command for command in commands))
        self.assertFalse(any(command.startswith("compose up -d backend") for command in commands))

    def test_restore_import_failure_stops_before_uploads(self):
        self.make_backup("20261205T120000Z")
        result = self.run_restore("20261205T120000Z", FAKE_IMPORT_STATUS="1")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("loading the database failed", result.stderr)
        commands = [self.join(command) for command in self.commands()]
        self.assertTrue(any("mysql -uroot" in command for command in commands))
        self.assertFalse(any("-xzf" in command for command in commands))
        self.assertFalse(any(command.startswith("compose up -d backend") for command in commands))

    def test_restore_upload_failure_stops_before_backend(self):
        self.make_backup("20261205T120000Z")
        result = self.run_restore("20261205T120000Z", FAKE_EXTRACT_STATUS="1")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("replacing the uploads failed", result.stderr)
        commands = [self.join(command) for command in self.commands()]
        self.assertTrue(any("mysql -uroot" in command for command in commands))
        self.assertTrue(any("-xzf" in command for command in commands))
        self.assertFalse(any(command.startswith("compose up -d backend") for command in commands))

    def test_restore_backend_start_failure_does_not_print_done(self):
        self.make_backup("20261205T120000Z")
        result = self.run_restore("20261205T120000Z", FAKE_BACKEND_UP_STATUS="1")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("backend did not start", result.stderr)
        self.assertNotIn("restore: done", result.stdout)

    def test_restore_list_needs_no_docker(self):
        self.make_backup("20261205T120000Z")
        result = subprocess.run(["bash", "restore.sh"], cwd=self.server, env=self.env,
                                capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("20261205T120000Z", result.stdout)
        self.assertEqual([], self.commands())


if __name__ == "__main__":
    unittest.main()
