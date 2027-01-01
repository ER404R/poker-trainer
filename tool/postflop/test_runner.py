"""Tests for tool/postflop/runner.py with a fake solver and exporter.

No real solves, cargo builds or GPU: the tests assemble the runner script the
way the parent assembler does (constants prepended), point --source at a fake
source tree whose integrated trainer_export is a small python script, and
exercise progress output, resume/corruption, --limit, validation, the lock and
the archive. Run with: python3 tool/postflop/test_runner.py
"""

import gzip
import hashlib
import json
import os
import signal
import shutil
import subprocess
import sys
import tarfile
import tempfile
import time
import unittest
from pathlib import Path
from unittest.mock import patch

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import runner  # noqa: E402

RUNNER_SRC = (HERE / "runner.py").read_text(encoding="utf-8")
PIN = "0" * 40
EXPORT_RS = "// fake exporter for tests\nfn main() {}\n"

FAKE_TRAINER = r'''#!/usr/bin/env python3
# Integrated solver+export stand-in: trainer_export <config> <export> <iters> <target>
import json, os, sys, time
args = sys.argv[1:]
cfg, out, iters, target = args[0], args[1], args[2], args[3]
log = os.environ.get("FAKE_LOG")
board = os.path.basename(cfg).replace(".json", "")
if log:
    with open(log, "a") as f:
        f.write("solve {} gpu={} threads={} iters={} target={}\n".format(
            board, os.environ.get("SOLVER_GPU", "unset"),
            os.environ.get("RAYON_NUM_THREADS", "unset"), iters, target))
time.sleep(float(os.environ.get("FAKE_SLEEP", "0")))
pct = float(os.environ.get("FAKE_DONE_PCT", "0.4"))
if board == os.environ.get("FAKE_FAIL_BOARD", ""):
    pct = 0.9
for i in (10, 100):
    print("iter {} exploitability {:.3f}% pot".format(i, pct + 0.15))
print("done: iter {} exploitability {}% pot".format(iters, pct))
mode = os.environ.get("FAKE_EXPORT", "ok")
if mode == "nonsense":
    with open(out, "w") as f:
        f.write("not json at all\n")
elif mode == "bad":
    node = {"path": [0], "player": 2, "pot": 1, "actions": [["fold", 0]],
            "freq": [1.0], "equity": [0.5, 0.5], "strong": [0.5, 0.5],
            "hands": [["AKs", 100, 255, 0]], "reach": 100}
    with open(out, "w") as f:
        json.dump({"iterations": 1, "nodes": [node]}, f)
else:
    node = {"path": [], "player": 0, "pot": 150,
            "actions": [["fold", 0], ["call", 150], ["raise", 300]],
            "freq": [3000, 4000, 3000], "equity": [4200, 5800],
            "strong": [5000, 5000],
            "hands": [["AcKc", 1000000, 127, 128, 0, 0, 10, 20]],
            "reach": 1000000}
    with open(out, "w") as f:
        json.dump({"iterations": int(iters), "nodes": [node]}, f)
'''


FAKE_CARGO = r'''#!/usr/bin/env python3
# Mock cargo: simulate an incremental build by (re)installing the fake
# trainer_export binary from FAKE_TRAINER.
import os
dst = os.path.join(os.getcwd(), "target", "release", "examples")
os.makedirs(dst, exist_ok=True)
path = os.path.join(dst, "trainer_export")
with open(path, "w") as f:
    f.write(os.environ["FAKE_TRAINER"])
os.chmod(path, 0o755)
'''


def job(board, opener="BTN", caller="BB"):
    return {"opener": opener, "caller": caller, "oop": "BB", "ip": "BTN",
            "config": {"board": board, "range_oop": "55+", "range_ip": "22+",
                       "tree": {"starting_pot": 60, "effective_stack": 970}}}


class RunnerTest(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp(prefix="postflop-test-"))
        self.addCleanup(lambda: shutil.rmtree(self.tmp, ignore_errors=True))
        self.src = self.tmp / "src"
        (self.src / "crates" / "solver" / "examples").mkdir(parents=True)
        (self.src / "Cargo.toml").write_text("[workspace]\n")
        self.bin = self.tmp / "bin"
        self.bin.mkdir()
        cargo = self.bin / "cargo"
        cargo.write_text(FAKE_CARGO)
        cargo.chmod(0o755)

    def assemble(self, inputs, pin=PIN, export_rs=EXPORT_RS):
        script = self.tmp / "assembled.py"
        script.write_text(
            "PIN = {!r}\nINPUTS = {!r}\nEXPORT_RS = {!r}\n\n".format(
                pin, inputs, export_rs) + RUNNER_SRC, encoding="utf-8")
        return script

    def make_work(self, name="work"):
        work = self.tmp / name
        work.mkdir()
        return work

    def run_runner(self, script, *args, env_extra=None):
        env = dict(os.environ)
        env["PATH"] = str(self.bin) + os.pathsep + env.get("PATH", "")
        env["FAKE_TRAINER"] = FAKE_TRAINER
        env.update(env_extra or {})
        p = subprocess.run([sys.executable, str(script),
                            "--source", str(self.src), *args],
                           env=env,
                           stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                           text=True, timeout=120)
        return p.returncode, p.stdout

    def log_lines(self, path):
        return Path(path).read_text().splitlines() if Path(path).exists() else []

    # -- end to end -------------------------------------------------------

    def test_full_run_progress_ledger_and_archive(self):
        inputs = [job("AsKd7h"), job("Ks7h2d")]
        script = self.assemble(inputs)
        work = self.make_work()
        log = self.tmp / "solve.log"
        rc, out = self.run_runner(script, "--work", str(work), "--cpu",
                                  env_extra={"FAKE_LOG": str(log)})
        self.assertEqual(rc, 0, out)
        self.assertIn("[1/2]", out)
        self.assertIn("[2/2]", out)
        self.assertIn("iter 100", out)
        self.assertEqual(len(self.log_lines(log)), 2)
        for inp in inputs:
            key = "{}-{}-{}".format(inp["opener"], inp["caller"],
                                    inp["config"]["board"])
            payload = runner.load_gzip_json(work / (key + ".json.gz"))
            self.assertEqual(runner.validate_app(payload), [])
            self.assertEqual(payload["version"], 1)
            self.assertEqual(payload["iterations"], 600)
            self.assertEqual(payload["exploitPct"], 0.4)
            self.assertEqual(payload["solver"], PIN)
        led = json.loads((work / "ledger.json").read_text())
        self.assertEqual(len(led["jobs"]), 2)
        self.assertEqual(len(list((work / "export").iterdir())), 0)
        arch = work / "postflop-v1.tar.gz"
        self.assertTrue(arch.exists())
        with tarfile.open(arch, "r:gz") as tf:
            names = sorted(m.name for m in tf.getmembers())
            self.assertEqual(names, ["BTN-BB-AsKd7h.json.gz",
                                     "BTN-BB-Ks7h2d.json.gz", "index.json"])
            idx = json.loads(tf.extractfile("index.json").read())
        self.assertEqual(idx["version"], 1)
        self.assertEqual(idx["solver"], PIN)
        self.assertEqual(len(idx["spots"]), 2)
        for spot in idx["spots"]:
            data = (work / spot["file"]).read_bytes()
            self.assertEqual(spot["sha256"], hashlib.sha256(data).hexdigest())
            self.assertEqual(spot["board"],
                             spot["file"].split("-")[-1].replace(".json.gz", ""))

    def test_limit_then_full_run_resumes_without_resolving(self):
        inputs = [job("AsKd7h", opener="BTN"), job("Ks7h2d", opener="CO")]
        script = self.assemble(inputs)
        work = self.make_work()
        log1, log2 = self.tmp / "a.log", self.tmp / "b.log"
        rc, out = self.run_runner(script, "--work", str(work), "--cpu",
                                  "--limit", "1", env_extra={"FAKE_LOG": str(log1)})
        self.assertEqual(rc, 0, out)
        self.assertEqual(len(self.log_lines(log1)), 1)
        with tarfile.open(work / "postflop-v1.tar.gz", "r:gz") as tf:
            self.assertEqual(len(json.loads(tf.extractfile("index.json").read())["spots"]), 1)
        rc, out = self.run_runner(script, "--work", str(work), "--cpu",
                                  env_extra={"FAKE_LOG": str(log2)})
        self.assertEqual(rc, 0, out)
        self.assertIn("cached, skip", out)
        lines = self.log_lines(log2)
        self.assertEqual(len(lines), 1, lines)
        self.assertIn("CO-BB-Ks7h2d", lines[0])
        with tarfile.open(work / "postflop-v1.tar.gz", "r:gz") as tf:
            self.assertEqual(len(json.loads(tf.extractfile("index.json").read())["spots"]), 2)

    def test_corrupted_output_is_reresolved(self):
        inputs = [job("AsKd7h")]
        script = self.assemble(inputs)
        work = self.make_work()
        rc, out = self.run_runner(script, "--work", str(work), "--cpu",
                                  env_extra={"FAKE_LOG": str(self.tmp / "c1.log")})
        self.assertEqual(rc, 0, out)
        path = work / "BTN-BB-AsKd7h.json.gz"
        data = bytearray(path.read_bytes())
        data[len(data) // 2] ^= 0xFF
        path.write_bytes(bytes(data))
        rc, out = self.run_runner(script, "--work", str(work), "--cpu",
                                  env_extra={"FAKE_LOG": str(self.tmp / "c2.log")})
        self.assertEqual(rc, 0, out)
        self.assertNotIn("cached, skip", out)
        self.assertEqual(len(self.log_lines(self.tmp / "c2.log")), 1)
        self.assertEqual(runner.validate_app(runner.load_gzip_json(path)), [])

    def test_target_not_met_fails_job_and_keeps_checkpoint_clean(self):
        inputs = [job("AsKd7h")]
        script = self.assemble(inputs)
        work = self.make_work()
        rc, out = self.run_runner(script, "--work", str(work), "--cpu",
                                  env_extra={"FAKE_LOG": str(self.tmp / "t.log"),
                                             "FAKE_DONE_PCT": "0.9"})
        self.assertEqual(rc, 1)
        self.assertIn("target not met", out)
        self.assertFalse((work / "BTN-BB-AsKd7h.json.gz").exists())
        self.assertFalse((work / "ledger.json").exists())
        self.assertEqual(len(list((work / "export").iterdir())), 0)
        self.assertFalse((work / "postflop-v1.tar.gz").exists())

    def test_invalid_export_rejected_and_checkpoint_deleted(self):
        for mode, needle in (("bad", "export invalid"),
                             ("nonsense", "invalid JSON")):
            with self.subTest(mode=mode):
                inputs = [job("AsKd7h")]
                script = self.assemble(inputs)
                work = self.make_work("work-" + mode)
                rc, out = self.run_runner(script, "--work", str(work), "--cpu",
                                          env_extra={"FAKE_LOG": str(self.tmp / (mode + ".log")),
                                                     "FAKE_EXPORT": mode})
                self.assertEqual(rc, 1)
                self.assertIn(needle, out)
                self.assertEqual(len(list((work / "export").iterdir())), 0)

    def test_interrupt_stops_child_cleanly(self):
        inputs = [job("AsKd7h")]
        script = self.assemble(inputs)
        work = self.make_work()
        env = dict(os.environ)
        env["PATH"] = str(self.bin) + os.pathsep + env.get("PATH", "")
        env["FAKE_TRAINER"] = FAKE_TRAINER
        env["FAKE_LOG"] = str(self.tmp / "i.log")
        env["FAKE_SLEEP"] = "30"
        p = subprocess.Popen([sys.executable, str(script),
                              "--source", str(self.src), "--work", str(work),
                              "--cpu"], env=env,
                             stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                             text=True)
        time.sleep(1.5)
        p.send_signal(signal.SIGINT)
        out, _ = p.communicate(timeout=60)
        rc = p.returncode
        self.assertEqual(rc, 130, out)
        self.assertIn("interrupted", out)
        self.assertEqual(len(list((work / "export").iterdir())), 0)
        self.assertFalse((work / "BTN-BB-AsKd7h.json.gz").exists())
        self.assertFalse((work / "runner.lock").exists())

    def test_runner_lock_blocks_second_runner(self):
        inputs = [job("AsKd7h")]
        script = self.assemble(inputs)
        work = self.make_work()
        with runner.RunnerLock(work):
            rc, out = self.run_runner(script, "--work", str(work), "--cpu")
        self.assertEqual(rc, 1)
        self.assertIn("another runner holds", out)
        self.assertEqual(len(self.log_lines(self.tmp / "lock.log")), 0)

    def test_local_nvrtc_beats_unversioned_system_toolkit(self):
        local = self.tmp / "wheel"
        local.mkdir()
        (local / "libnvrtc.so.12").touch()
        system = self.tmp / "cuda"
        system.mkdir()
        (system / "libnvrtc.so").touch()
        work = self.make_work()
        with patch.object(runner, "NVRTC_LIB_DIR", str(local)), \
                patch.object(runner, "CUDA_LIB_DIR", str(system)):
            for _ in range(2):  # Fresh run and resume.
                paths = runner.cuda_env(True, work)["LD_LIBRARY_PATH"].split(os.pathsep)
                selected = next(Path(d) / "libnvrtc.so" for d in paths
                                if (Path(d) / "libnvrtc.so").is_file())
                self.assertEqual(selected.resolve(), local / "libnvrtc.so.12")
                self.assertFalse((local / "libnvrtc.so").exists())

    def test_gpu_and_cpu_environment(self):
        inputs = [job("AsKd7h")]
        script = self.assemble(inputs)
        gpu_log, cpu_log = self.tmp / "g.log", self.tmp / "u.log"
        work_g = self.make_work("wg")
        work_c = self.make_work("wc")
        # An inherited SOLVER_GPU must not leak into a --cpu run.
        rc, out = self.run_runner(script, "--work", str(work_g),
                                  env_extra={"FAKE_LOG": str(gpu_log),
                                             "SOLVER_GPU": "1"})
        self.assertEqual(rc, 0, out)
        self.assertIn("gpu=1 threads=12 iters=600 target=0.5",
                      self.log_lines(gpu_log)[0])
        rc, out = self.run_runner(script, "--work", str(work_c), "--cpu",
                                  "--threads", "4",
                                  env_extra={"FAKE_LOG": str(cpu_log),
                                             "SOLVER_GPU": "1"})
        self.assertEqual(rc, 0, out)
        self.assertIn("gpu=unset threads=4", self.log_lines(cpu_log)[0])

    def test_missing_constants_and_bad_inputs(self):
        bare = self.tmp / "bare.py"
        bare.write_text(RUNNER_SRC, encoding="utf-8")
        rc, out = self.run_runner(bare, "--work", str(self.tmp / "w0"))
        self.assertEqual(rc, 2)
        self.assertIn("missing constant PIN", out)
        inputs = [job("AsKd7h"), job("AsKd7h")]
        script = self.assemble(inputs)
        rc, out = self.run_runner(script, "--work", str(self.tmp / "w1"), "--cpu")
        self.assertEqual(rc, 2)
        self.assertIn("duplicate job", out)

    def test_first_failure_stops_run_and_later_run_keeps_cache(self):
        boards = ["AsKd7h", "Ks7h2d", "7s6d5s"]
        inputs = [job(b) for b in boards]
        script = self.assemble(inputs)
        work = self.make_work()
        log1, log2 = self.tmp / "f1.log", self.tmp / "f2.log"
        rc, out = self.run_runner(script, "--work", str(work), "--cpu",
                                  env_extra={"FAKE_LOG": str(log1),
                                             "FAKE_FAIL_BOARD": "BTN-BB-" + boards[1]})
        self.assertEqual(rc, 1)
        self.assertIn("target not met", out)
        lines = self.log_lines(log1)
        self.assertEqual(len(lines), 2, lines)  # third job never attempted
        self.assertIn("AsKd7h", lines[0])
        self.assertIn("Ks7h2d", lines[1])
        led = json.loads((work / "ledger.json").read_text())
        self.assertEqual(list(led["jobs"]), ["BTN-BB-AsKd7h"])
        self.assertFalse((work / "postflop-v1.tar.gz").exists())
        # The completed job survives the failed run and the full retry.
        rc, out = self.run_runner(script, "--work", str(work), "--cpu",
                                  env_extra={"FAKE_LOG": str(log2)})
        self.assertEqual(rc, 0, out)
        self.assertIn("cached, skip", out)
        lines = self.log_lines(log2)
        self.assertEqual(len(lines), 2, lines)
        self.assertIn("Ks7h2d", lines[0])
        self.assertIn("7s6d5s", lines[1])
        with tarfile.open(work / "postflop-v1.tar.gz", "r:gz") as tf:
            self.assertEqual(
                len(json.loads(tf.extractfile("index.json").read())["spots"]), 3)

    # -- unit level -------------------------------------------------------

    def test_default_clone_workflow_under_work_build(self):
        fix = self.tmp / "fix"
        fix.mkdir()
        (fix / "a.txt").write_text("x\n")

        def git(*args):
            return subprocess.run(["git", "-C", str(fix), *args], check=True,
                                  stdout=subprocess.PIPE).stdout.decode().strip()
        git("init", "-q")
        git("add", "a.txt")
        git("-c", "user.name=t", "-c", "user.email=t@t", "commit", "-qm", "x")
        pin = git("rev-parse", "HEAD")
        base = self.tmp / "base"
        src = runner.ensure_source(base, pin, None, str(fix))
        self.assertEqual(src, (base / "build" / ("gtopen-" + pin)).resolve())
        self.assertTrue((src / ".git").is_dir())
        self.assertEqual(runner._git(src, "rev-parse", "HEAD"), pin)
        # An existing clean checkout is reused without refetching.
        self.assertEqual(runner.ensure_source(base, pin, None, str(fix)), src)
        # A dirty tracked tree fails the clean check (condition no longer
        # reversed: clean must pass, dirty must raise).
        (src / "a.txt").write_text("dirty\n")
        with self.assertRaises(runner.Fail):
            runner.ensure_source(base, pin, None, str(fix))
        # An unreachable pin fails the fetch.
        with self.assertRaises(runner.Fail):
            runner.ensure_source(self.tmp / "base2", "0" * 40, None, str(fix))

    def test_validate_input_and_fingerprint(self):
        self.assertEqual(runner.validate_input(0, job("AsKd7h")), [])
        self.assertTrue(runner.validate_input(0, {"opener": "BTN", "caller": "BB",
                                                  "oop": "BB", "ip": "BTN",
                                                  "config": {"board": "As Kd7h"}}))
        a = {"board": "AsKd7h", "tree": {"a": 1}}
        b = {"tree": {"a": 1}, "board": "AsKd7h"}
        self.assertEqual(runner.fingerprint(PIN, a, "x"),
                         runner.fingerprint(PIN, b, "x"))
        self.assertNotEqual(runner.fingerprint(PIN, a, "x"),
                            runner.fingerprint("1" * 40, a, "x"))
        self.assertNotEqual(runner.fingerprint(PIN, a, "x"),
                            runner.fingerprint(PIN, a, "y"))

    def test_validate_export_shapes(self):
        good = {"iterations": 600, "nodes": [{
            "path": [], "player": 0, "pot": 150,
            "actions": [["fold", 0], ["call", 150], ["raise", 300]],
            "freq": [3000, 4000, 3000], "equity": [4200, 5800],
            "strong": [5000, 5000],
            "hands": [["AcKc", 1000000, 127, 128, 0, 0, 10, 20]],
            "reach": 1000000}]}
        self.assertEqual(runner.validate_export(good), [])
        for mutate in (
            lambda n: n.__setitem__("hands", [["AKs", 100000, 256, 128, 0, 5, 10, 20]]),
            lambda n: n.__setitem__("freq", [0.3]),
            lambda n: n.__setitem__("equity", [0.42, 0.58]),
            lambda n: n.__setitem__("reach", 0.5),
            lambda n: n.__setitem__("pot", 150.5),
        ):
            bad = json.loads(json.dumps(good))
            mutate(bad["nodes"][0])
            self.assertTrue(runner.validate_export(bad))
        self.assertTrue(runner.validate_export({"iterations": "600", "nodes": []}))

    def test_file_ok_detects_checksum_and_schema(self):
        work = self.tmp / "fok"
        work.mkdir()
        payload = {"version": 1, "opener": "BTN", "caller": "BB", "oop": "BB",
                   "ip": "BTN", "board": "AsKd7h", "iterations": 600,
                   "exploitPct": 0.4,
                   "nodes": [{"path": [], "player": 0, "pot": 150,
                              "actions": [["fold", 0]], "freq": [10000],
                              "equity": [5000, 5000], "strong": [5000, 5000],
                              "hands": [["AcKc", 1000000, 255, 0]], "reach": 1000000}]}
        path = work / "x.json.gz"
        with gzip.open(str(path), "wt") as f:
            json.dump(payload, f)
        good = {"file": "x.json.gz",
                "sha256": runner.sha256_file(path)}
        self.assertTrue(runner.file_ok(work, good))
        self.assertFalse(runner.file_ok(work, dict(good, sha256="f" * 64)))
        payload["nodes"][0]["player"] = 2
        with gzip.open(str(path), "wt") as f:
            json.dump(payload, f)
        self.assertFalse(runner.file_ok(
            work, {"file": "x.json.gz", "sha256": runner.sha256_file(path)}))


if __name__ == "__main__":
    unittest.main()
