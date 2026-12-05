import hashlib
import json
import os
import shutil
import unittest
from pathlib import Path

import backup_restore as harness

ENABLED = os.environ.get("INATRACE_BACKUP_TEST") == "1"


class BackupRestoreCase(unittest.TestCase):
    """The real scripts against a disposable stack; subclasses choose the engine."""

    __test__ = False
    ENGINE = "mysql"

    @classmethod
    def setUpClass(cls):
        cls.target = harness.prepare(engine=cls.ENGINE)
        try:
            harness.check(cls.target)
            harness.start(cls.target)
            cls.scenario = harness.scenario(cls.target)
            cls.session = harness.login(cls.target, cls.scenario["email"])
            cls.document = harness.upload_document(cls.target, cls.session)
            manifest = harness.manifest(cls.target)
            (cls.target.directory / "manifest.json").write_text(json.dumps(manifest, indent=2))
            evidence = os.environ.get("INATRACE_BACKUP_EVIDENCE")
            if evidence:
                Path(evidence).mkdir(parents=True, exist_ok=True)
                (Path(evidence) / "manifest.json").write_text(json.dumps(manifest, indent=2))
        except Exception:
            try:
                harness.down(cls.target)
            except Exception:
                pass
            shutil.rmtree(cls.target.directory, ignore_errors=True)
            raise

    @classmethod
    def tearDownClass(cls):
        try:
            harness.down(cls.target)
        finally:
            shutil.rmtree(cls.target.directory, ignore_errors=True)

    def setUp(self):
        self.assertTrue(harness.backend_healthy(self.target), "the backend is not healthy")

    def mutate(self) -> dict:
        return harness.mutate(self.target)

    def test_a_quiesced_backup_restores_the_exact_snapshot(self):
        before = harness.snapshot(self.target)
        stamp = harness.backup(self.target)
        self.assertEqual([], harness.valid_pair(self.target, stamp))

        mutation = self.mutate()
        self.assertEqual(mutation["company"], harness.snapshot(self.target)["company"])
        self.assertEqual(1, harness.feedback_rows(self.target, mutation["feedback"]))

        done = harness.restore(self.target, stamp)
        self.assertEqual(0, done.returncode, done.stderr)
        self.assertIn("restore: done", done.stdout)
        self.assertTrue(harness.backend_healthy(self.target), "the backend did not come back healthy")

        after = harness.snapshot(self.target)
        self.assertEqual(before["company"], after["company"], "the company name was not restored")
        self.assertEqual(before["counts"], after["counts"], "the database does not match the snapshot")
        self.assertEqual(before["uploads"], after["uploads"], "the uploads do not match the snapshot")
        self.assertEqual(before["schema"], after["schema"], "the migration history changed")
        self.assertEqual(0, harness.feedback_rows(self.target, mutation["feedback"]),
                         "the post-backup feedback survived the restore")
        self.assertTrue(harness.label_is_public(self.target, self.scenario["label"]),
                        "the public label is not readable after the restore")
        self.assertEqual(200, harness.write_feedback(self.target, self.scenario["label"],
                                                     "written after the restore"),
                         "the application cannot write after the restore")

        stored = harness.uploads(self.target)
        matches = [path for path in stored if path.endswith(self.document["key"])]
        self.assertEqual(1, len(matches), stored)
        self.assertEqual(hashlib.sha256(self.document["content"]).hexdigest(), stored[matches[0]],
                         "the uploaded document bytes changed")

    def test_a_truncated_database_archive_changes_nothing(self):
        stamp = harness.backup(self.target)
        mutation = self.mutate()
        archive = self.target.server / "backups" / f"{stamp}-db.sql.gz"
        archive.write_bytes(archive.read_bytes()[:-8])

        done = harness.restore(self.target, stamp)
        self.assertNotEqual(done.returncode, 0)
        self.assertNotIn("restore: done", done.stdout)
        self.assertTrue(harness.backend_healthy(self.target), "a corrupt archive stopped the backend")
        self.assertEqual(mutation["company"], harness.snapshot(self.target)["company"],
                         "the corrupt archive was restored anyway")

    def test_a_corrupt_uploads_archive_changes_nothing(self):
        stamp = harness.backup(self.target)
        mutation = self.mutate()
        (self.target.server / "backups" / f"{stamp}-storage.tar.gz").write_bytes(b"not a tar")

        done = harness.restore(self.target, stamp)
        self.assertNotEqual(done.returncode, 0)
        self.assertNotIn("restore: done", done.stdout)
        self.assertTrue(harness.backend_healthy(self.target), "a corrupt archive stopped the backend")
        self.assertEqual(mutation["company"], harness.snapshot(self.target)["company"],
                         "the database was imported from a pair with a corrupt uploads archive")

    def test_a_missing_half_of_the_pair_changes_nothing(self):
        stamp = harness.backup(self.target)
        mutation = self.mutate()
        (self.target.server / "backups" / f"{stamp}-storage.tar.gz").unlink()

        done = harness.restore(self.target, stamp)
        self.assertNotEqual(done.returncode, 0)
        self.assertIn("not found", done.stderr)
        self.assertTrue(harness.backend_healthy(self.target), "a half pair stopped the backend")
        self.assertEqual(mutation["company"], harness.snapshot(self.target)["company"],
                         "a half pair was restored anyway")


@unittest.skipUnless(ENABLED, "set INATRACE_BACKUP_TEST=1 to use the disposable Docker stack")
@unittest.skipUnless(shutil.which("docker"), "Docker is not available")
class MySQLBackupRestoreTest(BackupRestoreCase):
    __test__ = True
    ENGINE = "mysql"


@unittest.skipUnless(ENABLED, "set INATRACE_BACKUP_TEST=1 to use the disposable Docker stack")
@unittest.skipUnless(shutil.which("docker"), "Docker is not available")
class PostgreSQLBackupRestoreTest(BackupRestoreCase):
    __test__ = True
    ENGINE = "postgresql"


if __name__ == "__main__":
    unittest.main()
