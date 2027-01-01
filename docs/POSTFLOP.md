# Postflop data import

The first postflop release ships three CPU-generated sample spots. The
remote GPU run generates all **750** jobs: 15 position pairs × 50 curated
boards. Its final archive is `flop-work/postflop-v1.tar.gz`, next to
`ledger.json` in the GPU machine's work directory.

## When the archive arrives

1. Keep the archive and its work directory until the import passes.
2. Run the check from this project's root, using the same checkout that
   produced `private/generate_flops.py`. The private script supplies the
   exact schedule, solver pin, exporter source, iteration count and quality
   target; do not substitute a different generated script.
3. After a successful check, import with `--apply`. This replaces
   `assets/postflop` with index plus all 750 data files; it removes any
   stale starter files and does not run the solver.
4. Run `python3 tool/postflop/test_import.py`,
   `python3 tool/postflop/test_runner.py`, `bash tool/check.sh`, and the
   device integration suite. Confirm exactly 750 entries in the bundled
   index, 15 pairs, 50 boards, and both players/positions represented.
5. Inspect the final diff and APK assets. Keep the GPU archive outside
   source control. Only commit after review; pushing and releasing remain
   separate, explicitly requested actions.

```sh
python3 tool/postflop/import.py /path/to/postflop-v1.tar.gz --check
python3 tool/postflop/import.py /path/to/postflop-v1.tar.gz --apply
```

The importer checks every job against the expected schedule, not just the
row count. It verifies checksums, schema, positions, solver pin, iteration
count and exploitability target, and rejects duplicate/missing jobs, extra
files, absolute/traversal paths and malformed archives. It stages all data
and validates it again before replacing the directory; a failure leaves the
existing assets intact. The existing three samples remain valid subset jobs
until the complete archive replaces them.
