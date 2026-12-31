#!/usr/bin/env bash
# CPU-only desktop tool. Never included in the app or run by release CI.
set -euo pipefail
umask 077
cd "$(dirname "$0")/../.."
if [[ $# != 6 || ! $1 =~ ^[456]$ || ! $2 =~ ^(100|200)$ ||
      ! $3 =~ ^[1-9][0-9]{2,8}$ || ! $4 =~ ^(0|[1-9][0-9]{0,4})$ ||
      ! $5 =~ ^(0|[1-9][0-9]{0,8})$ || ! $6 =~ ^[1-9][0-9]{0,8}$ ]] ||
    (( $4 > 10000 || ($4 == 0) != ($5 == 0) )); then
  echo 'Usage: bash tool/gtopen/generate.sh <4|5|6 seats> <100|200 BB> <iterations >=100> <rake basis points> <cap milli-BB> <revision>' >&2
  exit 2
fi
pin=eb3496c8b2cbf376e142d60da10cbaea31c05b74
src="$PWD/build/gtopen-$pin"
out="$PWD/private/gtopen-$1-$2-nfnd-$4-$5-r$6.json"
[[ ! -e $out ]] || { echo "Already exists: $out. Choose a new revision." >&2; exit 1; }
mkdir -p build private
if [[ ! -d $src/.git ]]; then
  git clone --revision="$pin" --depth 1 --filter=blob:none --no-checkout \
    https://github.com/Linusteller/GTOpen.git "$src"
  git -C "$src" sparse-checkout set crates/solver/src crates/solver/examples \
    crates/server/src cache tools/datagen research/preflop-evolution/behavior/pass3
  git -C "$src" checkout --detach "$pin"
fi
[[ $(git -C "$src" rev-parse HEAD) == "$pin" ]] && git -C "$src" diff --quiet HEAD -- || {
  echo "Expected clean pinned GTOpen sources in $src" >&2; exit 1;
}
tmp=$(mktemp "$PWD/private/.gtopen.XXXXXXXX")
trap 'rm -f -- "$tmp"' EXIT
cp tool/gtopen/poker_trainer.rs "$src/crates/solver/examples/"
(
  cd "$src"
  CARGO_TARGET_DIR="$src/target" cargo build --locked --release -p solver --example poker_trainer
  # Ignore solver research switches inherited from the shell.
  env -i PATH="$PATH" RAYON_NUM_THREADS="${RAYON_NUM_THREADS:-8}" \
    target/release/examples/poker_trainer "$@" "$pin" "$(date -u +%FT%TZ)" "$tmp"
)
dart run tool/audit_preflop.dart "$tmp"
# Install only a validated pack; never replace an existing revision.
ln "$tmp" "$out"
echo "Saved unverified private pack: $out"
