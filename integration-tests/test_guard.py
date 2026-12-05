import copy
import shutil
import tempfile
import unittest
from pathlib import Path
from unittest import mock

import backup_restore as harness


class TargetTest(unittest.TestCase):
    """check() refuses anything that is not the disposable stack, before a script can
    stop the backend, drop the database or replace the uploads."""

    ENGINE = "mysql"

    def setUp(self):
        self.addCleanup(self.cleanup)
        self.folder = Path(tempfile.mkdtemp(prefix="inatrace-guard-"))
        self.target = harness.prepare(self.folder, self.ENGINE)
        self.config = harness.resolved(self.target)

    def cleanup(self):
        shutil.rmtree(self.folder, ignore_errors=True)

    def service(self, name: str) -> dict:
        return self.config["services"][name]

    def assert_refused(self, config: dict, *words: str) -> None:
        found = harness.problems(self.target, config)
        self.assertTrue(found, "the guard accepted a target it does not own")
        message = " ".join(found)
        for word in words:
            self.assertIn(word, message)

    def test_the_prepared_target_is_accepted(self):
        self.assertEqual([], harness.problems(self.target, self.config))

    def test_the_project_name_has_the_test_prefix(self):
        self.assertTrue(self.target.project.startswith(harness.PREFIX))
        other = harness.prepare(self.folder / "second", self.ENGINE)
        self.assertNotEqual(self.target.project, other.project)
        self.assertTrue((other.directory / harness.MARKER).read_text().strip(), other.project)

    def test_a_missing_marker_is_refused(self):
        (self.target.directory / harness.MARKER).unlink()
        self.assert_refused(self.config, "no TARGET")

    def test_a_marker_naming_another_project_is_refused(self):
        (self.target.directory / harness.MARKER).write_text("someone-else\n")
        self.assert_refused(self.config, "no TARGET")

    def test_a_project_without_the_prefix_is_refused(self):
        self.target = harness.Target(directory=self.folder, server=self.target.server,
                                     project="inatrace", backend_port=self.target.backend_port,
                                     engine=self.ENGINE)
        (self.folder / harness.MARKER).write_text("inatrace\n")
        self.config["name"] = "inatrace"
        for volume in self.config["volumes"].values():
            volume["name"] = volume["name"].replace(self.target.project + "_", "inatrace_")
        self.assert_refused(self.config, "prefix")

    def test_another_resolved_project_is_refused(self):
        self.config["name"] = "someone-elses-project"
        self.assert_refused(self.config, "someone-elses-project")

    def test_an_external_volume_is_refused(self):
        self.config["volumes"][self.target.db_service] = {"name": "shared", "external": True}
        self.assert_refused(self.config, "external")

    def test_a_volume_owned_by_another_project_is_refused(self):
        self.config["volumes"]["storage"] = {"name": "production_storage"}
        self.assert_refused(self.config, "production_storage")

    def test_a_bind_mount_outside_the_run_directory_is_refused(self):
        self.service("backend")["volumes"][0]["source"] = "/srv/inatrace/backend.properties"
        self.assert_refused(self.config, "/srv/inatrace")

    def test_a_port_on_every_interface_is_refused(self):
        self.service("backend")["ports"][0]["host_ip"] = ""
        self.assert_refused(self.config, "all interfaces")

    def test_a_port_other_than_the_allocated_one_is_refused(self):
        other = str(self.target.backend_port + 1)
        self.service("backend")["ports"][0]["published"] = other
        self.assert_refused(self.config, other)

    def test_a_privileged_service_is_refused(self):
        self.service("backend")["privileged"] = True
        self.assert_refused(self.config, "privileged")

    def test_the_host_network_is_refused(self):
        self.service("backend")["network_mode"] = "host"
        self.assert_refused(self.config, "host network")

    def test_an_unpinned_image_is_refused(self):
        self.service("backend")["image"] = "ghcr.io/agstack/inatrace-backend"
        self.assert_refused(self.config, "not pinned")

    def test_every_problem_is_reported_at_once(self):
        broken = copy.deepcopy(self.config)
        broken["name"] = "elsewhere"
        broken["services"]["backend"]["privileged"] = True
        found = harness.problems(self.target, broken)
        self.assertEqual(2, len(found), found)

    def test_a_foreign_target_is_refused_before_restore_runs(self):
        with mock.patch.object(harness, "resolved",
                               return_value={**self.config, "name": "someone-else"}), \
                mock.patch.object(harness, "run_script") as script:
            with self.assertRaises(harness.Refused):
                harness.restore(self.target, "20260101T000000Z")
            script.assert_not_called()

    def test_a_missing_marker_is_refused_before_restore_runs(self):
        (self.target.directory / harness.MARKER).unlink()
        with mock.patch.object(harness, "resolved", return_value=self.config), \
                mock.patch.object(harness, "run_script") as script:
            with self.assertRaises(harness.Refused):
                harness.restore(self.target, "20260101T000000Z")
            script.assert_not_called()

    def test_a_foreign_target_is_refused_before_the_stack_is_removed(self):
        with mock.patch.object(harness, "resolved", return_value={**self.config, "name": "someone-else"}), \
                mock.patch.object(harness, "compose") as compose:
            with self.assertRaises(harness.Refused):
                harness.down(self.target)
            compose.assert_not_called()


class MySQLTargetTest(TargetTest):
    ENGINE = "mysql"


class PostgreSQLTargetTest(TargetTest):
    ENGINE = "postgresql"


if __name__ == "__main__":
    unittest.main()
