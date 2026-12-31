#!/usr/bin/env python3
"""Signing helpers for the permanent private Poker Trainer release key.

Two explicit subcommands (stdlib only, no secret values are ever printed):

  python3 tool/signing.py init
      Create the dedicated private key .release-private/release.jks
      (RSA 4096, 10000 days) and .release-private/credentials.json holding
      ANDROID_STORE_PASSWORD, ANDROID_KEY_PASSWORD and ANDROID_KEY_ALIAS.
      Passwords are strong and random; keytool receives them via
      -storepass:env / -keypass:env. Idempotent: an existing complete key is
      left untouched, and a partial state (one of the two files) is refused.

  python3 tool/signing.py upload [--force]
      Explicit, separate opt-in to push the four GitHub Actions secrets
      ANDROID_STORE_PASSWORD, ANDROID_KEY_PASSWORD, ANDROID_KEY_ALIAS and
      KEY_JKS (base64 of the keystore) to ER404R/poker-trainer, each via
      stdin. Never creates a key. Refuses to overwrite secrets that already
      exist remotely unless --force is given.
"""

from __future__ import annotations

import argparse
import base64
import hashlib
import json
import os
import secrets
import shutil
import string
import subprocess
import sys
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
PRIVATE_DIR = REPO_ROOT / ".release-private"
KEYSTORE_PATH = PRIVATE_DIR / "release.jks"
CREDENTIALS_PATH = PRIVATE_DIR / "credentials.json"
CERT_PIN = REPO_ROOT / "android/release-cert.sha256"

CREDENTIAL_KEYS = ("ANDROID_STORE_PASSWORD", "ANDROID_KEY_PASSWORD", "ANDROID_KEY_ALIAS")
KEY_ALIAS = "poker-trainer"
GH_REPO = "ER404R/poker-trainer"
GH_SECRETS = (*CREDENTIAL_KEYS, "KEY_JKS")

PASSWORD_ALPHABET = string.ascii_letters + string.digits + "!#$%&()*+,-.<=>?@[]^_{|}~"
PASSWORD_LENGTH = 40


def fail(message: str) -> None:
    print(f"signing.py: error: {message}", file=sys.stderr)
    raise SystemExit(1)


def load_credentials() -> dict[str, str]:
    """Read credentials.json, requiring all credential keys. Never prints values."""
    try:
        data = json.loads(CREDENTIALS_PATH.read_text(encoding="utf-8"))
    except FileNotFoundError:
        fail(f"{CREDENTIALS_PATH} is missing; run `python3 tool/signing.py init` first.")
    except json.JSONDecodeError:
        fail(f"{CREDENTIALS_PATH} is not valid JSON.")
    if not isinstance(data, dict) or any(key not in data for key in CREDENTIAL_KEYS):
        fail(f"{CREDENTIALS_PATH} is missing one of: {', '.join(CREDENTIAL_KEYS)}.")
    return {key: str(data[key]) for key in CREDENTIAL_KEYS}


def check_pin(credentials: dict[str, str], *, initial: bool = False) -> None:
    certificate = subprocess.check_output(
        ["keytool", "-exportcert", "-keystore", str(KEYSTORE_PATH),
         "-alias", credentials["ANDROID_KEY_ALIAS"], "-storepass:env", "ANDROID_STORE_PASSWORD"],
        env={**os.environ, **credentials},
    )
    pin = hashlib.sha256(certificate).hexdigest()
    if initial:
        with CERT_PIN.open("x") as f:
            f.write(pin + "\n")
    if not CERT_PIN.exists() or CERT_PIN.read_text().strip() != pin:
        fail("Signing certificate mismatch. Restore the original key and credentials.")
    print(f"Release certificate SHA-256: {pin}")


def cmd_init(_args: argparse.Namespace) -> None:
    keystore_exists = KEYSTORE_PATH.exists()
    credentials_exists = CREDENTIALS_PATH.exists()
    if keystore_exists and credentials_exists:
        check_pin(load_credentials())
        PRIVATE_DIR.chmod(0o700)
        KEYSTORE_PATH.chmod(0o600)
        CREDENTIALS_PATH.chmod(0o600)
        print(f"Already initialized; {KEYSTORE_PATH} left untouched (alias {KEY_ALIAS}).")
        return
    if keystore_exists or credentials_exists:
        present, missing = ("keystore", "credentials.json") if keystore_exists else ("credentials.json", "keystore")
        fail(
            f"Partial state in {PRIVATE_DIR}: {present} exists but {missing} does not. "
            "Restore both files from your backup."
        )
    if CERT_PIN.exists():
        fail("A release certificate is already pinned. Restore .release-private/ from backup.")

    PRIVATE_DIR.mkdir(mode=0o700, exist_ok=True)
    PRIVATE_DIR.chmod(0o700)
    store_password = "".join(secrets.choice(PASSWORD_ALPHABET) for _ in range(PASSWORD_LENGTH))
    # keytool's PKCS12 provider uses the same password for both.
    key_password = store_password
    # keytool reads the passwords from the environment, never from argv or a file.
    env = {**os.environ, "ANDROID_STORE_PASSWORD": store_password, "ANDROID_KEY_PASSWORD": key_password}
    command = [
        "keytool", "-genkeypair",
        "-keystore", str(KEYSTORE_PATH),
        "-storetype", "PKCS12",
        "-storepass:env", "ANDROID_STORE_PASSWORD",
        "-keypass:env", "ANDROID_KEY_PASSWORD",
        "-alias", KEY_ALIAS,
        "-keyalg", "RSA", "-keysize", "4096", "-validity", "10000",
        "-dname", "CN=Poker Trainer, O=Poker Trainer",
    ]
    try:
        subprocess.run(command, env=env, check=True, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
    except FileNotFoundError:
        fail("keytool not found; install a JDK and retry.")
    except subprocess.CalledProcessError as exc:
        fail(f"keytool failed: {exc.stderr.decode(errors='replace').strip() or exc.returncode}")
    KEYSTORE_PATH.chmod(0o600)
    credentials = {
        "ANDROID_STORE_PASSWORD": store_password,
        "ANDROID_KEY_PASSWORD": key_password,
        "ANDROID_KEY_ALIAS": KEY_ALIAS,
    }
    CREDENTIALS_PATH.write_text(json.dumps(credentials, indent=2) + "\n", encoding="utf-8")
    CREDENTIALS_PATH.chmod(0o600)
    check_pin(credentials, initial=True)
    print(f"Created {KEYSTORE_PATH} and {CREDENTIALS_PATH} (alias {KEY_ALIAS}).")


def remote_secret_names() -> set[str]:
    try:
        result = subprocess.run(
            ["gh", "secret", "list", "--repo", GH_REPO, "--json", "name"],
            capture_output=True, text=True, check=True,
        )
    except FileNotFoundError:
        fail("gh CLI not found; install it and run `gh auth login` first.")
    except subprocess.CalledProcessError as exc:
        fail(f"`gh secret list` failed: {exc.stderr.strip() or exc.returncode}")
    return {item["name"] for item in json.loads(result.stdout or "[]")}


def cmd_upload(args: argparse.Namespace) -> None:
    credentials = load_credentials()  # fails if the key was never initialized.
    if not KEYSTORE_PATH.is_file():
        fail(f"{KEYSTORE_PATH} is missing; run `python3 tool/signing.py init` first.")
    check_pin(credentials)
    values = {
        "ANDROID_STORE_PASSWORD": credentials["ANDROID_STORE_PASSWORD"],
        "ANDROID_KEY_PASSWORD": credentials["ANDROID_KEY_PASSWORD"],
        "ANDROID_KEY_ALIAS": credentials["ANDROID_KEY_ALIAS"],
        "KEY_JKS": base64.b64encode(KEYSTORE_PATH.read_bytes()).decode("ascii"),
    }
    clashes = sorted(set(GH_SECRETS) & remote_secret_names())
    if clashes and not args.force:
        fail(f"Repository secrets already set: {', '.join(clashes)}. Rerun with --force to overwrite.")
    for name in GH_SECRETS:
        try:
            subprocess.run(
                ["gh", "secret", "set", name, "--repo", GH_REPO],
                input=values[name], text=True, check=True,
                stdout=subprocess.DEVNULL, stderr=subprocess.PIPE,
            )
        except subprocess.CalledProcessError as exc:
            fail(f"`gh secret set {name}` failed: {exc.stderr.strip() or exc.returncode}")
    print(f"Uploaded {', '.join(GH_SECRETS)} to {GH_REPO}.")


def main(argv: list[str] | None = None) -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    subparsers = parser.add_subparsers(dest="command", required=True)
    subparsers.add_parser("init", help="create the permanent private release key (idempotent, never overwrites)")
    upload = subparsers.add_parser("upload", help="push signing secrets to GitHub (never creates a key)")
    upload.add_argument("--force", action="store_true", help="overwrite signing secrets that already exist remotely")
    args = parser.parse_args(argv)
    {"init": cmd_init, "upload": cmd_upload}[args.command](args)


if __name__ == "__main__":
    main()
