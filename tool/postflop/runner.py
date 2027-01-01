"""Postflop trainer-pack runner.

The assembler prepends three constants before this file, then the file is run
directly with python3:

    PIN        full GTOpen git SHA (str)
    INPUTS     list of {'opener','caller','oop','ip','config'} dicts in run
               order; config is the complete spot JSON for the integrated
               trainer_export binary (board, range_oop, range_ip, tree; money
               units are centi-BB)
    EXPORT_RS  Rust source written to crates/solver/examples/trainer_export.rs

Usage: python3 runner.py [--work DIR] [--cpu] [--threads N] [--limit N]
                         [--source DIR]

Defaults: GPU solve (CachyOS), ./flop-work work directory, 12 solver threads.
The pinned GTOpen checkout is fetched into <work>/build/gtopen-<PIN> like
tool/gtopen/generate.sh (temp directory plus atomic move); --source points at
an already-checked-out (pinned) source tree to skip the fetch. Each INPUTS job
is solved and exported by one integrated trainer_export binary (600 iterations,
0.5% pot target) that prints progress on stdout and writes the export JSON to a
temporary file; the runner validates it and stores one gzip JSON file per job.
The first failed job stops the run. Completed jobs are resumed from a SHA-256
ledger; --limit only narrows this run and never marks the whole pack done. On
completion a postflop-v1.tar.gz archive is built in the work directory.
"""

import argparse
import fcntl
import gzip
import hashlib
import io
import json
import os
import re
import shutil
import signal
import subprocess
import sys
import tarfile
import time
from pathlib import Path

ARTIFACT_VERSION = 1
SOLVE_ITERS = "600"
SOLVE_TARGET_PCT = 0.5
DEFAULT_THREADS = 12
GTOPEN_URL = "https://github.com/Linusteller/GTOpen.git"
SPARSE_DIRS = ["crates/solver/src", "crates/solver/examples",
               "crates/server/src", "cache/contextual", "tools/datagen",
               "research/preflop-evolution/behavior/pass3"]
CUDA_LIB_DIR = "/opt/cuda/lib64"
NVRTC_LIB_DIR = "~/.local/cuda-nvrtc/nvidia/cuda_nvrtc/lib"
ARCHIVE_NAME = "postflop-v1.tar.gz"

DONE_RE = re.compile(r"^done: iter (\d+) exploitability ([0-9.]+)% pot")
ITER_RE = re.compile(r"^iter\s+(\d+)\s+exploitability\s+([0-9.]+)% pot")
NAME_RE = re.compile(r"^[A-Za-z0-9]+$")


class Fail(Exception):
    """A job or run failure the runner reports and exits non-zero for."""


def is_num(x):
    return isinstance(x, (int, float)) and not isinstance(x, bool)


def is_int(x):
    return isinstance(x, int) and not isinstance(x, bool)


def sha256_text(s):
    return hashlib.sha256(s.encode("utf-8")).hexdigest()


def sha256_file(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def job_key(inp):
    return "{}-{}-{}".format(inp["opener"], inp["caller"], inp["config"]["board"])


def fingerprint(pin, cfg, export_rs):
    """CPU/GPU may differ slightly, but must pass the same quality gate."""
    h = hashlib.sha256()
    h.update("v{}\n{}\n{}\n{}\n{}\n{}\n".format(
        ARTIFACT_VERSION, pin, SOLVE_ITERS, SOLVE_TARGET_PCT,
        json.dumps(cfg, sort_keys=True, separators=(",", ":")),
        sha256_text(export_rs),
    ).encode("utf-8"))
    return h.hexdigest()


def validate_input(idx, inp):
    """Structural checks on one INPUTS entry; the solver validates the tree."""
    problems = []
    if not isinstance(inp, dict):
        return ["input {}: not an object".format(idx)]
    for k in ("opener", "caller", "oop", "ip"):
        v = inp.get(k)
        if not isinstance(v, str) or not NAME_RE.match(v):
            problems.append("input {}: {} must be a plain name".format(idx, k))
    cfg = inp.get("config")
    if not isinstance(cfg, dict):
        problems.append("input {}: config must be an object".format(idx))
        return problems
    board = cfg.get("board")
    if not isinstance(board, str) or not NAME_RE.match(board):
        problems.append("input {}: config.board must be a plain name".format(idx))
    if not isinstance(cfg.get("tree"), dict):
        problems.append("input {}: config.tree must be an object".format(idx))
    return problems


def _check_node(i, n, problems):
    if not isinstance(n, dict):
        problems.append("node {}: not an object".format(i))
        return
    path = n.get("path")
    if not isinstance(path, list) or any(
        not isinstance(a, int) or isinstance(a, bool) or a < 0 for a in path
    ):
        problems.append("node {}: path must be a list of non-negative ints".format(i))
    if not is_int(n.get("player")) or n.get("player") not in (0, 1):
        problems.append("node {}: player must be 0 or 1".format(i))
    pot = n.get("pot")
    if not isinstance(pot, int) or isinstance(pot, bool) or pot < 0:
        problems.append("node {}: pot must be a non-negative int".format(i))
    actions = n.get("actions")
    if not isinstance(actions, list) or not actions:
        problems.append("node {}: actions must be a non-empty list".format(i))
        actions = []
    else:
        for a in actions:
            if (not isinstance(a, list) or len(a) != 2
                    or a[0] not in ("check", "bet", "fold", "call", "raise")
                    or not isinstance(a[1], int) or isinstance(a[1], bool)):
                problems.append("node {}: actions entries must be [kind, centiBB]".format(i))
                break
    freq = n.get("freq")
    if not isinstance(freq, list) or len(freq) != len(actions) \
            or not all(is_int(x) and 0 <= x <= 10000 for x in freq) \
            or abs(sum(freq) - 10000) > 2:
        problems.append("node {}: freq must be one int 0..10000 per action".format(i))
    for key in ("equity", "strong"):
        v = n.get(key)
        if not isinstance(v, list) or len(v) != 2 \
                or not all(is_int(x) and 0 <= x <= 10000 for x in v):
            problems.append("node {}: {} must be two ints 0..10000".format(i, key))
    reach = n.get("reach")
    if not is_int(reach) or reach < 0:
        problems.append("node {}: reach must be a non-negative int (ppm)".format(i))
    hands = n.get("hands")
    if not isinstance(hands, list) or not hands:
        problems.append("node {}: hands must be a non-empty list".format(i))
        return
    want = 2 + 2 * len(actions)
    for h in hands:
        if (not isinstance(h, list) or len(h) != want or not isinstance(h[0], str)
                or not re.fullmatch(r"(?:[2-9TJQKA][cdhs]){2}", h[0])
                or not is_int(h[1]) or h[1] <= 0):
            problems.append(
                "node {}: hands rows must be [combo, reach int, freqs 0..255, "
                "EV loss ints]".format(i))
            break
        if any(not is_int(x) or not 0 <= x <= 255
               for x in h[2:2 + len(actions)]):
            problems.append("node {}: hand action frequencies must be ints 0..255".format(i))
            break
        losses = h[2 + len(actions):]
        if (abs(sum(h[2:2 + len(actions)]) - 255) > 2 or
                not all(is_int(x) and x >= 0 for x in losses) or 0 not in losses):
            problems.append("node {}: invalid strategy or EV losses".format(i))
            break


def validate_export(obj):
    """Validate the trainer_export JSON; return a list of problems."""
    if not isinstance(obj, dict):
        return ["export is not an object"]
    it = obj.get("iterations")
    if not isinstance(it, int) or isinstance(it, bool) or it < 0:
        return ["export iterations must be a non-negative int"]
    nodes = obj.get("nodes")
    if not isinstance(nodes, list) or not nodes:
        return ["export nodes must be a non-empty list"]
    problems = []
    paths = set()
    for i, n in enumerate(nodes):
        _check_node(i, n, problems)
        if problems:
            break
        path = tuple(n["path"])
        if (path in paths or (path and path[:-1] not in paths)
                or (not path and n["reach"] != 1000000)):
            problems.append("node {}: missing parent/root or duplicate".format(i))
        paths.add(path)
    return problems


def validate_app(payload):
    """Validate one completed job file for resume; return problems."""
    problems = []
    if not isinstance(payload, dict):
        return ["job file is not an object"]
    if payload.get("version") != ARTIFACT_VERSION:
        problems.append("version must be {}".format(ARTIFACT_VERSION))
    for k in ("opener", "caller", "oop", "ip", "board"):
        v = payload.get(k)
        if not isinstance(v, str) or not v:
            problems.append("{} must be a non-empty string".format(k))
    if not is_num(payload.get("exploitPct")) or not 0 <= payload["exploitPct"] <= SOLVE_TARGET_PCT:
        problems.append("invalid exploitability or target not reached")
    return problems + validate_export(payload)


def load_gzip_json(path):
    with gzip.open(path, "rt", encoding="utf-8") as f:
        return json.load(f)


def load_ledger(path):
    if not path.exists():
        return {"version": ARTIFACT_VERSION, "jobs": {}}
    try:
        led = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError) as e:
        raise Fail("ledger {} is unreadable: {}".format(path, e))
    if not isinstance(led, dict) or not isinstance(led.get("jobs"), dict):
        raise Fail("ledger {} is malformed".format(path))
    led["version"] = ARTIFACT_VERSION
    return led


def save_ledger(path, led):
    tmp = path.with_suffix(".json.tmp")
    tmp.write_text(json.dumps(led, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    os.replace(str(tmp), str(path))


class RunnerLock:
    """Linux releases the work directory lock even on a crash or SIGKILL."""

    def __init__(self, path):
        self.path = path

    def __enter__(self):
        self.fd = os.open(self.path, os.O_RDONLY | os.O_DIRECTORY)
        try:
            fcntl.flock(self.fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            os.close(self.fd)
            raise Fail("another runner holds {}".format(self.path))
        return self

    def __exit__(self, *exc):
        os.close(self.fd)


def ensure_source(base, pin, source_arg, url=GTOPEN_URL):
    """Return the absolute GTOpen source tree, fetching it if needed.

    base is the absolute work directory; a fresh checkout lands in
    <base>/build/gtopen-<pin>, assembled in a temp directory and moved into
    place atomically so an interrupted setup cannot leave a half checkout.
    """
    if source_arg:
        src = Path(source_arg).resolve()
        if not (src / "crates" / "solver").is_dir():
            raise Fail("--source {} has no crates/solver".format(src))
        head = _git(src, "rev-parse", "HEAD")
        if head is None:
            print("note: {} is not a git checkout; pin {} not verified".format(src, pin))
        else:
            _check_source(src, pin)
        return src
    src = (Path(base) / "build" / ("gtopen-" + pin)).resolve()
    if (src / ".git").is_dir():
        _check_source(src, pin)
        return src
    if src.exists():
        raise Fail("{} exists but is not a git checkout".format(src))
    tmp = src.parent / (src.name + ".tmp")
    if tmp.exists():
        shutil.rmtree(tmp)
    tmp.mkdir(parents=True)
    run_tool(["git", "init", "-q", str(tmp)], desc="git init")
    run_tool(["git", "-C", str(tmp), "remote", "add", "origin", url],
             desc="git remote add")
    run_tool(["git", "-C", str(tmp), "fetch", "--depth=1",
              "--filter=blob:none", "origin", pin], desc="git fetch pin")
    run_tool(["git", "-C", str(tmp), "sparse-checkout", "init", "--cone"],
             desc="sparse-checkout init")
    run_tool(["git", "-C", str(tmp), "sparse-checkout", "set"] + SPARSE_DIRS,
             desc="sparse-checkout set")
    run_tool(["git", "-C", str(tmp), "checkout", "--detach", "FETCH_HEAD"],
             desc="checkout pin")
    _check_source(tmp, pin)
    os.replace(str(tmp), str(src))
    return src


def _check_source(src, pin):
    head = _git(src, "rev-parse", "HEAD")
    if head != pin:
        raise Fail("{} is at {} not the pin {}".format(src, head, pin))
    # git diff --quiet exits 1 (dirty) -> _git returns None; a clean tree
    # exits 0 with empty output.
    if _git(src, "diff", "--quiet", "HEAD", "--") is None:
        raise Fail("expected clean pinned GTOpen sources in {}".format(src))


def run_tool(cmd, desc, cwd=None, env=None):
    """Run a setup command (git, cargo) to completion, streaming output."""
    print("+ " + " ".join(cmd))
    rc = subprocess.call(cmd, cwd=str(cwd) if cwd else None, env=env)
    if rc != 0:
        raise Fail("{} failed (exit {})".format(desc, rc))


def _git(src, *args):
    """Run a git command, return stripped stdout, or None on failure."""
    p = subprocess.run(["git", "-C", str(src)] + list(args),
                       stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    if p.returncode != 0:
        return None
    return p.stdout.decode("utf-8", "replace").strip()


def cuda_env(gpu, work):
    """Env additions for builds and solves; CUDA libs where installed."""
    env = os.environ.copy()
    if not gpu:
        return env
    local = Path(NVRTC_LIB_DIR).expanduser()
    extra = [str(local), CUDA_LIB_DIR]
    # cudarc tries libnvrtc.so before libnvrtc.so.12 across *all* library
    # directories. The pip wheel only ships the latter. Without an alias a
    # newer /opt/cuda compiler can win even when listed last, producing PTX
    # the installed driver cannot load. Don't modify the user's pip install.
    compiler = local / "libnvrtc.so.12"
    if compiler.is_file():
        alias = work / "nvrtc" / "libnvrtc.so"
        alias.parent.mkdir(exist_ok=True)
        if not alias.is_symlink() and not alias.exists():
            alias.symlink_to(compiler)
        if not alias.is_symlink() or alias.resolve() != compiler.resolve():
            raise Fail("unexpected NVRTC alias at {}".format(alias))
        extra.insert(0, str(alias.parent))
        print("Using local CUDA compiler:", compiler)
    paths = [p for p in extra if Path(p).is_dir()]
    if paths:
        env["LD_LIBRARY_PATH"] = os.pathsep.join(
            paths + [env.get("LD_LIBRARY_PATH", "")]).rstrip(os.pathsep)
    else:
        print("warning: no CUDA libraries at {} or {}".format(*extra))
    return env


def ensure_build(src, export_rs, gpu, env):
    """Write the integrated solver+export example and build it.

    Cargo's incremental cache makes the build a no-op when nothing changed,
    so it always runs; identical exporter source is not rewritten (that would
    churn the mtime and force a rebuild).
    """
    examples = src / "crates" / "solver" / "examples"
    examples.mkdir(parents=True, exist_ok=True)
    export_path = examples / "trainer_export.rs"
    if not export_path.exists() or export_path.read_text(encoding="utf-8") != export_rs:
        export_path.write_text(export_rs, encoding="utf-8")
    trainer = src / "target" / "release" / "examples" / "trainer_export"
    if shutil.which("cargo") is None:
        raise Fail("cargo not found on PATH; build trainer_export first")
    cmd = ["cargo", "build", "--locked", "--release", "-p", "solver",
           "--example", "trainer_export"]
    if gpu:
        cmd.append("--features")
        cmd.append("gpu")
    build_env = dict(env)
    build_env["CARGO_TARGET_DIR"] = str(src / "target")
    run_tool(cmd, "cargo build", cwd=src, env=build_env)
    if not trainer.exists():
        raise Fail("build did not produce trainer_export")
    return trainer


class Progress:
    """The bar includes cached results; only fresh solves inform the ETA."""

    def __init__(self, total, stream=None):
        self.total = total
        self.out = stream or sys.stdout
        self.tty = hasattr(self.out, "isatty") and self.out.isatty()
        self.width = 20
        self.done = 0
        self.fresh = 0
        self.elapsed = 0
        self.pos = 0
        self.t0 = None
        self.last_len = 0

    def _bar(self):
        filled = round(self.done * self.width / self.total) if self.total else 0
        return "[" + "#" * filled + "-" * (self.width - filled) + "]"

    def _eta(self):
        if not self.fresh or self.done >= self.total:
            return ""
        per = self.elapsed / self.fresh
        return "  eta {}".format(_fmt_secs(per * (self.total - self.done)))

    def _fmt(self, text):
        return "[{}/{}] {} {}{}".format(self.pos, self.total, self._bar(),
                                        text, self._eta())

    def job(self, pos, text):
        self.pos = pos
        self.t0 = time.monotonic()
        self._emit(self._fmt(text))

    def update(self, text):
        self._emit(self._fmt(text))

    def finished(self):
        self.done += 1
        self.fresh += 1
        self.elapsed += time.monotonic() - self.t0
        self._emit(self._fmt("done"))

    def skipped(self, pos, text):
        self.pos = pos
        self.done += 1
        self._emit(self._fmt(text + " cached, skip"))

    def _emit(self, line):
        if self.tty:
            self.out.write("\r" + line)
            self.out.write(" " * max(0, self.last_len - len(line)))
            self.out.flush()
            self.last_len = len(line)
        else:
            print(line)
            self.out.flush()


def _fmt_secs(s):
    s = int(max(0, s))
    if s < 60:
        return "{}s".format(s)
    if s < 3600:
        return "{}m{:02d}s".format(s // 60, s % 60)
    return "{}h{:02d}m".format(s // 3600, (s % 3600) // 60)


class Runner:
    def __init__(self, inputs, work, gpu, threads, trainer, env, progress, pin):
        self.inputs = inputs
        self.work = work
        self.gpu = gpu
        self.threads = threads
        self.trainer = trainer
        self.env = env
        self.progress = progress
        self.pin = pin
        self.stop = False
        self.child = None

    def on_signal(self, signum, frame):
        self.stop = True
        if self.child is not None and self.child.poll() is None:
            try:
                os.killpg(self.child.pid, signal.SIGINT)
            except OSError:
                pass

    def spawn(self, cmd, on_line=None, env=None):
        """Run cmd with stdout streamed line by line; return the exit code."""
        try:
            p = subprocess.Popen(cmd, stdout=subprocess.PIPE,
                                 stderr=subprocess.STDOUT,
                                 text=True, bufsize=1, start_new_session=True,
                                 env=env if env is not None else self.env)
        except OSError as e:
            raise Fail("cannot run {}: {}".format(cmd[0], e))
        self.child = p
        try:
            while True:
                line = p.stdout.readline()
                if on_line is not None and line:
                    on_line(line.rstrip("\n"))
                if not line:
                    break
                if self.stop and p.poll() is None:
                    try:
                        os.killpg(p.pid, signal.SIGINT)
                    except OSError:
                        pass
            return p.wait()
        finally:
            self.child = None
            if p.stdout is not None:
                p.stdout.close()

    def run_job(self, inp, fp, pos, progress_label):
        key = job_key(inp)
        cfg_path = self.work / "configs" / (key + ".json")
        cfg_path.parent.mkdir(parents=True, exist_ok=True)
        cfg_path.write_text(json.dumps(inp["config"], sort_keys=True) + "\n",
                            encoding="utf-8")
        exp_path = self.work / "export" / (key + ".json")
        exp_path.parent.mkdir(parents=True, exist_ok=True)
        job_env = dict(self.env)
        job_env["RAYON_NUM_THREADS"] = str(self.threads)
        if self.gpu:
            job_env["SOLVER_GPU"] = "1"
        else:
            job_env.pop("SOLVER_GPU", None)
        try:
            self.progress.job(pos, "{} ({})".format(
                progress_label,
                "gpu" if self.gpu else "cpu"))
            done = {}

            def on_line(line):
                m = DONE_RE.match(line)
                if m:
                    done["iter"] = int(m.group(1))
                    done["pct"] = float(m.group(2))
                    return
                m = ITER_RE.match(line)
                if m:
                    self.progress.update("{} iter {} ({}% pot)".format(
                        progress_label, m.group(1), m.group(2)))
                    return
                print(line)

            rc = self.spawn([str(self.trainer), str(cfg_path), str(exp_path),
                             SOLVE_ITERS, str(SOLVE_TARGET_PCT)],
                            on_line=on_line, env=job_env)
            if rc != 0:
                raise Fail("{}: trainer_export exited {}{}".format(
                    progress_label, rc,
                    "" if self.gpu else " (cpu mode; no gpu fallback attempted)"))
            if "pct" not in done:
                raise Fail("{}: no done line from trainer_export".format(
                    progress_label))
            if done["pct"] > SOLVE_TARGET_PCT + 1e-9:
                raise Fail("{}: target not met ({}% > {}%)".format(
                    progress_label, done["pct"], SOLVE_TARGET_PCT))
            if not exp_path.is_file():
                raise Fail("{}: trainer_export wrote no export file".format(
                    progress_label))
            try:
                payload = json.loads(exp_path.read_text(encoding="utf-8"))
            except ValueError as e:
                raise Fail("{}: export file invalid JSON: {}".format(
                    progress_label, e))
            problems = validate_export(payload)
            if problems:
                raise Fail("{}: export invalid: {}".format(
                    progress_label, "; ".join(problems[:3])))
            if payload["iterations"] != done["iter"]:
                raise Fail("{}: iteration count mismatch".format(progress_label))
            out = self.work / (key + ".json.gz")
            app = {
                "version": ARTIFACT_VERSION,
                "opener": inp["opener"],
                "caller": inp["caller"],
                "oop": inp["oop"],
                "ip": inp["ip"],
                "board": inp["config"]["board"],
                "iterations": payload["iterations"],
                "exploitPct": done["pct"],
                "nodes": payload["nodes"],
                "solver": self.pin,
            }
            tmp = out.with_suffix(".gz.tmp")
            with gzip.open(str(tmp), "wt", encoding="utf-8", compresslevel=6) as f:
                json.dump(app, f, separators=(",", ":"), sort_keys=True)
            os.replace(str(tmp), str(out))
            return {
                "file": out.name,
                "sha256": sha256_file(out),
                "fingerprint": fp,
                "iterations": payload["iterations"],
                "exploitPct": done["pct"],
                "completedAt": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
            }
        finally:
            if exp_path.exists():
                exp_path.unlink()


def file_ok(work, entry):
    """Resume check: file present, checksum matches the ledger, schema valid."""
    path = work / entry.get("file", "")
    if not path.is_file():
        return False
    if sha256_file(path) != entry.get("sha256"):
        return False
    try:
        return not validate_app(load_gzip_json(path))
    except (OSError, ValueError):
        return False


def make_archive(work, pin, order, ledger):
    """tar.gz with one file per completed job plus index.json."""
    spots = []
    members = []
    for inp in order:
        entry = ledger["jobs"].get(job_key(inp))
        if not entry or entry.get("fingerprint") != fingerprint(
                pin, inp["config"], EXPORT_RS):
            continue
        path = work / entry["file"]
        if not path.is_file():
            continue
        spots.append({
            "file": entry["file"],
            "opener": inp["opener"],
            "caller": inp["caller"],
            "board": inp["config"]["board"],
            "oop": inp["oop"],
            "ip": inp["ip"],
            "sha256": entry["sha256"],
        })
        members.append((entry["file"], path))
    if not spots:
        raise Fail("nothing to archive")
    index = {"version": ARTIFACT_VERSION, "solver": pin, "spots": spots}
    out = work / ARCHIVE_NAME
    tmp = work / (ARCHIVE_NAME + ".tmp")
    with open(tmp, "wb") as raw:
        with gzip.GzipFile(filename="", mode="wb", fileobj=raw, mtime=0) as gz:
            with tarfile.open(fileobj=gz, mode="w") as tf:
                data = json.dumps(index, indent=2, sort_keys=True).encode("utf-8")
                info = tarfile.TarInfo("index.json")
                info.size = len(data)
                info.mtime = 0
                info.mode = 0o644
                tf.addfile(info, io.BytesIO(data))
                for name, path in members:
                    info = tarfile.TarInfo(name)
                    info.size = path.stat().st_size
                    info.mtime = 0
                    info.mode = 0o644
                    with open(path, "rb") as f:
                        tf.addfile(info, f)
    os.replace(str(tmp), str(out))
    return out, len(spots)


def main(argv):
    for name in ("PIN", "INPUTS", "EXPORT_RS"):
        if name not in globals():
            print("missing constant {}: the assembler must prepend PIN, "
                  "INPUTS and EXPORT_RS".format(name), file=sys.stderr)
            return 2
    ap = argparse.ArgumentParser(
        description="Generate the postflop trainer pack for the pinned inputs.")
    ap.add_argument("--work", default="flop-work",
                    help="work directory (default ./flop-work)")
    ap.add_argument("--cpu", action="store_true", help="solve on the CPU")
    ap.add_argument("--threads", type=int, default=DEFAULT_THREADS,
                    help="solver threads (default {})".format(DEFAULT_THREADS))
    ap.add_argument("--limit", type=int, default=None,
                    help="run only the first N jobs (smoke test; a later "
                         "full run still processes the rest)")
    ap.add_argument("--source", default=None,
                    help="use an existing pinned GTOpen checkout instead of "
                         "fetching <work>/build/gtopen-<PIN>")
    args = ap.parse_args(argv)
    if args.threads < 1:
        print("--threads must be >= 1", file=sys.stderr)
        return 2
    inputs = INPUTS
    if not isinstance(inputs, list) or not inputs:
        print("INPUTS must be a non-empty list", file=sys.stderr)
        return 2
    problems = []
    seen = {}
    for i, inp in enumerate(inputs):
        problems += validate_input(i, inp)
        if isinstance(inp, dict) and isinstance(inp.get("config"), dict):
            key = job_key(inp) if NAME_RE.match(str(inp.get("opener", ""))) else None
            if key in seen:
                problems.append("input {}: duplicate job {}".format(i, key))
            seen[key] = i
    if problems:
        for p in problems:
            print(p, file=sys.stderr)
        return 2
    jobs = inputs
    if args.limit is not None:
        if args.limit < 1:
            print("--limit must be >= 1", file=sys.stderr)
            return 2
        jobs = inputs[:args.limit]
    gpu = not args.cpu
    work = Path(args.work).resolve()
    work.mkdir(parents=True, exist_ok=True)
    try:
        with RunnerLock(work):
            src = ensure_source(work, PIN, args.source)
            env = cuda_env(gpu, work)
            trainer = ensure_build(src, EXPORT_RS, gpu, env)
            ledger = load_ledger(work / "ledger.json")
            progress = Progress(len(jobs))
            runner = Runner(jobs, work, gpu, args.threads, trainer,
                            env, progress, PIN)
            signal.signal(signal.SIGINT, runner.on_signal)
            signal.signal(signal.SIGTERM, runner.on_signal)
            for i, inp in enumerate(jobs):
                if runner.stop:
                    break
                label = "{} vs {} {}".format(
                    inp["opener"], inp["caller"], inp["config"]["board"])
                fp = fingerprint(PIN, inp["config"], EXPORT_RS)
                entry = ledger["jobs"].get(job_key(inp))
                if entry and entry.get("fingerprint") == fp \
                        and file_ok(work, entry):
                    progress.skipped(i + 1, label)
                    continue
                try:
                    entry = runner.run_job(inp, fp, i + 1, label)
                except Fail as e:
                    if runner.stop:
                        break
                    print("\nFAIL {}: {}".format(label, e), file=sys.stderr)
                    print("stopping at first failed job; completed jobs are "
                          "kept and a later run retries from here",
                          file=sys.stderr)
                    return 1
                ledger["jobs"][job_key(inp)] = entry
                save_ledger(work / "ledger.json", ledger)
                progress.finished()
            if runner.stop:
                print("\ninterrupted; run the same command to resume", file=sys.stderr)
                return 130
            print()
            out, n = make_archive(work, PIN, jobs, ledger)
            print("archive {} ({} jobs)".format(out, n))
    except KeyboardInterrupt:
        print("\ninterrupted; run the same command to resume", file=sys.stderr)
        return 130
    except (Fail, OSError) as e:
        print("error: {}".format(e), file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
