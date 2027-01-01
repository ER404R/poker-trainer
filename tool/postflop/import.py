#!/usr/bin/env python3
"""Validate a GPU-generated flop archive and stage it in the Flutter assets.

Run from this project's root after checking out the same generator sources:
  python3 tool/postflop/import.py /path/to/postflop-v1.tar.gz --apply

Reads the schedule, solver pin and exporter source from the committed
generate_flops.py. Does not run the solver or modify GPU-machine files.
"""

import argparse
import gzip
import hashlib
import json
import os
from pathlib import Path, PurePosixPath
import runpy
import sys
import tarfile
import tempfile

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import runner

MAX_ARCHIVE_BYTES = 256 * 1024 * 1024
MAX_MEMBER_BYTES = 8 * 1024 * 1024
TOTAL_LIMIT = 256 * 1024 * 1024


def read_expected(project):
    script = runpy.run_path(str(project / "private" / "generate_flops.py"))
    expected = {
        runner.job_key(inp): (
            runner.fingerprint(script["PIN"], inp["config"], script["EXPORT_RS"]),
            inp,
        )
        for inp in script["INPUTS"]
    }
    count = len(expected)
    if count != len(script["INPUTS"]):
        raise runner.Fail("generated schedule contains duplicate jobs")
    return script["PIN"], expected


def read_archive(path):
    """Read a single stream, bound sizes, verify members and return bytes."""
    size = path.stat().st_size
    if size > MAX_ARCHIVE_BYTES:
        raise runner.Fail("archive is larger than {} bytes".format(MAX_ARCHIVE_BYTES))
    with open(path, "rb") as raw:
        with tarfile.open(fileobj=raw, mode="r|gz") as tar:
            members = {}
            total = 0
            index = None
            for member in tar:
                name = member.name
                if name in members:
                    raise runner.Fail("duplicate archive member: " + name)
                relative = PurePosixPath(name)
                if (len(name) > 200 or relative.is_absolute() or ".." in relative.parts
                        or (name != "index.json" and (
                            len(relative.parts) != 1 or not name.endswith(".json.gz")))):
                    raise runner.Fail("unexpected archive path: " + name)
                if not member.isfile() or member.size > MAX_MEMBER_BYTES:
                    raise runner.Fail("unexpected member size: " + name)
                total += member.size
                if total > TOTAL_LIMIT:
                    raise runner.Fail("archive exceeds total uncompressed size limit")
                content = tar.extractfile(member).read()
                if len(content) != member.size:
                    raise runner.Fail("truncated archive member: " + name)
                if name == "index.json":
                    index = json.loads(content)
                else:
                    members[name] = content
            if index is None:
                raise runner.Fail("missing index.json")
            return index, members


def check_jobs(index, members, pin, expected):
    """Return jobs verified against the schedule; no file writes."""
    if index.get("version") != runner.ARTIFACT_VERSION or index.get("solver") != pin:
        raise runner.Fail("archive version or solver pin does not match the generator")
    rows = index.get("spots")
    if not isinstance(rows, list) or len(rows) != len(expected):
        raise runner.Fail("archive must contain exactly 750 spot rows")
    seen = set()
    for row in rows:
        if not isinstance(row, dict):
            raise runner.Fail("spot row is not an object")
        key = "{}-{}-{}".format(row.get("opener"), row.get("caller"), row.get("board"))
        if key in seen:
            raise runner.Fail("duplicate spot row: " + key)
        seen.add(key)
        if key not in expected:
            raise runner.Fail("unexpected job: " + key)
        fp, inp = expected[key]
        for field in ("opener", "caller", "oop", "ip"):
            if row.get(field) != inp[field]:
                raise runner.Fail("mismatched job metadata: " + key)
        if row.get("board") != inp["config"]["board"]:
            raise runner.Fail("mismatched job metadata: " + key)
        name = row.get("file")
        if name not in members:
            raise runner.Fail("missing data file: " + str(name))
        content = members[name]
        if hashlib.sha256(content).hexdigest() != row.get("sha256"):
            raise runner.Fail("checksum mismatch: " + str(name))
        payload = json.loads(gzip.decompress(content))
        if payload.get("solver") != pin:
            raise runner.Fail("job solver pin mismatch: " + key)
        if runner.validate_app(payload):
            raise runner.Fail("invalid job: " + key)
    if seen != set(expected):
        raise runner.Fail("missing jobs: " + ", ".join(sorted(set(expected) - seen)))


def validate_archive(path, project):
    """Compare the complete archive with the expected schedule, not just its count."""
    pin, expected = read_expected(project)
    index, members = read_archive(path)
    check_jobs(index, members, pin, expected)
    return index, members


def stage(destination, project):
    """Read members once, then replace the directory after all checks pass."""
    project = project.resolve()
    index, members = validate_archive(destination, project)
    # Validation reads once; staging consumes the same bytes.
    assets = (project / "assets" / "postflop").resolve()
    if assets.parent != project / "assets":
        raise runner.Fail("destination is outside the project")
    if not assets.is_dir():
        raise runner.Fail("assets/postflop directory is missing")
    old = assets.resolve()
    with tempfile.TemporaryDirectory(prefix=".import-", dir=assets.parent) as tmp:
        staged = Path(tmp) / "assets" / "postflop"
        staged.mkdir(parents=True)
        index_path = staged / "index.json"
        # Preserve existing checksum format; deterministic index avoids timestamp changes.
        with open(index_path, "wb") as f:
            f.write(json.dumps(index, indent=2, sort_keys=True).encode("utf-8") + b"\n")
        for name, content in members.items():
            with open(staged / name, "wb") as f:
                f.write(content)
            os.chmod(staged / name, 0o644)
        # Revalidate staged files, not only the source archive.
        file_ok_all(staged, index["spots"])
        # Linux renameat2 is not needed here: swap directory, keep previous tree.
        previous = Path(tmp) / "previous"
        os.replace(old, previous)
        try:
            os.replace(staged, old)
        except OSError:
            os.replace(previous, old)
            raise
    return len(index["spots"])


def file_ok_all(directory, rows):
    for row in rows:
        if not runner.file_ok(directory, row):
            raise runner.Fail("checksum/schema check failed: " + str(row.get("file")))


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("archive", type=Path)
    ap.add_argument("--project", type=Path, default=HERE.parent.parent)
    ap.add_argument("--check", action="store_true", help="only validate (default)")
    ap.add_argument("--apply", action="store_true", help="replace assets/postflop")
    args = ap.parse_args(argv)
    if args.check and args.apply:
        ap.error("choose either --check or --apply")
    try:
        if args.apply:
            count = stage(args.archive, args.project)
            print("Imported {} spots into assets/postflop; previous files are not kept in Git.".format(count))
        else:
            validate_archive(args.archive, args.project)
            print("All 750 jobs, metadata, checksums and quality limits verified.")
    except (runner.Fail, OSError, ValueError, KeyError, TypeError) as e:
        print("Import failed: {}".format(e), file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
