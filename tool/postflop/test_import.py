#!/usr/bin/env python3
"""Archive import/apply tests using 750 temporary jobs and real assets layout."""
import gzip
import hashlib
import io
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tarfile
import tempfile
import unittest

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import runner
import importlib.util

spec = importlib.util.spec_from_file_location("postflop_import", HERE / "import.py")
importer = importlib.util.module_from_spec(spec)
spec.loader.exec_module(importer)
PIN = "1" * 40
SOURCE = "// fixture exporter\n"


def fixture(root, count=750):
    project = root / "project"
    (project / "private").mkdir(parents=True)
    inputs = []
    for i in range(count):
        pair = i // 2
        board = "AsKd7h" if i % 2 == 0 else "Ks7d2c"
        opener, caller = f"BTN{pair}", f"BB{pair}"
        inputs.append({"opener": opener, "caller": caller, "oop": opener,
                       "ip": caller, "config": {"board": board,
                       "tree": {"starting_pot": 600, "effective_stack": 9700}}})
    (project / "private" / "generate_flops.py").write_text(
        "#!/usr/bin/env python3\nPIN={!r}\nEXPORT_RS={!r}\nINPUTS={}\n".format(PIN, SOURCE, repr(inputs)))
    assets = project / "assets" / "postflop"
    assets.mkdir(parents=True)
    rows, members, data = [], {}, {}
    for inp in inputs:
        name = "{}-{}-{}.json.gz".format(inp["opener"], inp["caller"], inp["config"]["board"])
        payload = {"version": 1, "solver": PIN, "opener": inp["opener"], "caller": inp["caller"],
                   "oop": inp["oop"], "ip": inp["ip"], "board": inp["config"]["board"],
                   "iterations": 600, "exploitPct": .3, "nodes": [
                       {"path": [], "player": 0, "pot": 150,
                        "actions": [["check", 0], ["bet", 300]],
                        "freq": [4000, 6000], "equity": [4000, 6000], "strong": [0, 0],
                        "reach": 1000000, "hands": [["AcKc", 1000000, 127, 128, 0, 0]]}]}
        data[name] = gzip.compress(json.dumps(payload).encode())
        members[name] = data[name]
        rows.append({"file": name, "sha256": hashlib.sha256(data[name]).hexdigest(),
                     **{k: inp[k] for k in ("opener", "caller", "oop", "ip")},
                     "board": inp["config"]["board"]})
    archive = root / "input.tar.gz"
    with tarfile.open(archive, "w:gz", format=tarfile.PAX_FORMAT) as tar:
        entries = [("index.json", json.dumps({"version": 1, "solver": PIN, "spots": rows}).encode())] + list(members.items())
        for name, content in entries:
            info = tarfile.TarInfo(name)
            info.size = len(content)
            tar.addfile(info, io.BytesIO(content))
    return project, archive, data, rows


class ImportTest(unittest.TestCase):
    def setUp(self):
        self.root = Path(tempfile.mkdtemp(prefix="import-test-", dir="/tmp/opencode"))
        self.addCleanup(lambda: shutil.rmtree(self.root, ignore_errors=True))
        self.project, self.archive, self.data, self.rows = fixture(self.root)
        self.pin, self.expected = importer.read_expected(self.project)

    def test_full_validity_and_apply(self):
        old = self.project / "assets" / "postflop" / "OLD.json"
        old.write_text("obsolete")
        index, members = importer.validate_archive(self.archive, self.project)
        self.assertEqual(index["spots"], self.rows)
        self.assertEqual(importer.stage(self.archive, self.project), 750)
        self.assertEqual(len(list((self.project / "assets" / "postflop").iterdir())), 751)
        self.assertFalse(old.exists())
        importer.file_ok_all(self.project / "assets" / "postflop", index["spots"])

    def test_each_missing_member_rejected(self):
        index, members = importer.read_archive(self.archive)
        for name in members:
            with self.assertRaises(runner.Fail):
                importer.check_jobs(index, {k: v for k, v in members.items() if k != name}, self.pin, self.expected)

    def test_bad_checksum_metadata_incomplete_schedule_and_corruption(self):
        index, members = importer.read_archive(self.archive)
        mutations = [
            lambda r: r.__setitem__("sha256", "f" * 64),
            lambda r: r.__setitem__("board", "Qs7d2c"),
            lambda r: r.__setitem__("ip", "BB"),
        ]
        for mutate in mutations:
            copy = json.loads(json.dumps(index))
            mutate(copy["spots"][0])
            with self.assertRaises(runner.Fail):
                importer.check_jobs(copy, members, self.pin, self.expected)
        for key, value in [("solver", "2" * 40), ("version", 2)]:
            copy = json.loads(json.dumps(index))
            copy[key] = value
            with self.assertRaises(runner.Fail):
                importer.check_jobs(copy, members, self.pin, self.expected)
        for rows in (index["spots"][:2], index["spots"] * 2):
            with self.assertRaises(runner.Fail):
                importer.check_jobs({**index, "spots": rows}, members, self.pin, self.expected)
        for content in (b"broken", gzip.compress(b"{}")):
            with self.assertRaises(runner.Fail):
                importer.check_jobs(index, {self.rows[0]["file"]: content}, self.pin, self.expected)

    def test_path_traversal_absolute_and_links_rejected(self):
        archive = self.root / "bad.tar.gz"
        for name in ("../escape", "/absolute", "a/../b.json.gz"):
            with tarfile.open(archive, "w:gz") as tar:
                info = tarfile.TarInfo(name)
                info.size = 1
                tar.addfile(info, io.BytesIO(b"x"))
            with self.assertRaises(runner.Fail):
                importer.read_archive(archive)
        with tarfile.open(archive, "w:gz") as tar:
            info = tarfile.TarInfo("solutions/link.json.gz")
            info.type = tarfile.SYMTYPE
            info.linkname = "../outside"
            tar.addfile(info)
        with self.assertRaises(runner.Fail):
            importer.read_archive(archive)

    def test_cli_apply_and_conflicting_flags(self):
        for flag in ("--check", "--apply"):
            result = subprocess.run([sys.executable, str(HERE / "import.py"), str(self.archive),
                                     "--project", str(self.project), flag], capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            if flag == "--apply":
                importer.file_ok_all(self.project / "assets" / "postflop", self.rows)
        result = subprocess.run([sys.executable, str(HERE / "import.py"), str(self.archive),
                                 "--project", str(self.project), "--check", "--apply"], capture_output=True, text=True)
        self.assertEqual(result.returncode, 2)


if __name__ == "__main__":
    unittest.main()
