#!/usr/bin/env python3
"""Interactively create a local Linux user account."""

from __future__ import annotations

import argparse
import getpass
import os
import pwd
import re
import shutil
import subprocess
import sys
from pathlib import Path
from typing import Callable, Optional, Sequence


USERNAME_PATTERN = re.compile(r"[a-z_][a-z0-9_-]{0,31}\Z")
MIN_PASSWORD_LENGTH = 12


class AccountCreationError(Exception):
    """Raised when account creation cannot safely continue."""


def prompt_username(input_fn: Callable[[str], str] = input) -> str:
    while True:
        username = input_fn("Username: ").strip()
        if not USERNAME_PATTERN.fullmatch(username):
            print("Use 1-32 lowercase letters, digits, underscores, or hyphens; start with a letter or underscore.")
            continue
        try:
            pwd.getpwnam(username)
        except KeyError:
            return username
        print(f"User {username!r} already exists.")


def prompt_shell(input_fn: Callable[[str], str] = input) -> str:
    shells_file = Path("/etc/shells")
    if shells_file.is_file():
        allowed_shells = {
            line.strip()
            for line in shells_file.read_text(encoding="utf-8").splitlines()
            if line.strip().startswith("/") and not line.lstrip().startswith("#")
        }
    else:
        allowed_shells = set()

    default_shell = "/bin/bash"
    if default_shell not in allowed_shells:
        if not allowed_shells:
            raise AccountCreationError("No permitted login shells were found in /etc/shells.")
        default_shell = sorted(allowed_shells)[0]

    while True:
        shell = input_fn(f"Login shell [{default_shell}]: ").strip() or default_shell
        shell_path = Path(shell)
        if shell in allowed_shells and shell_path.is_file() and os.access(shell_path, os.X_OK):
            return shell
        print("Choose an executable login shell listed in /etc/shells.")


def prompt_password(getpass_fn: Callable[[str], str] = getpass.getpass) -> str:
    while True:
        password = getpass_fn("New account password (12+ characters): ")
        if len(password) < MIN_PASSWORD_LENGTH:
            print(f"Use at least {MIN_PASSWORD_LENGTH} characters.")
            continue
        if ":" in password or any(ord(character) < 32 or ord(character) == 127 for character in password):
            print("Password cannot contain a colon or control-line characters.")
            continue
        confirmation = getpass_fn("Confirm password: ")
        if password != confirmation:
            print("Passwords do not match.")
            continue
        return password


def create_account(
    username: str,
    full_name: str,
    shell: str,
    password: str,
    dry_run: bool = False,
) -> None:
    command = [
        "useradd",
        "--create-home",
        "--home-dir",
        f"/home/{username}",
        "--shell",
        shell,
        "--password",
        "!",
    ]
    if full_name:
        command.extend(["--comment", full_name])
    command.append(username)

    if dry_run:
        print("Dry run: account was not created.")
        return

    try:
        result = subprocess.run(command, check=False, text=True, capture_output=True)
    except OSError as error:
        raise AccountCreationError(f"Could not run useradd: {error}") from error
    if result.returncode:
        detail = result.stderr.strip() or result.stdout.strip() or "useradd failed without details"
        raise AccountCreationError(f"Could not create {username!r}: {detail}")

    try:
        result = subprocess.run(
            ["chpasswd"],
            input=f"{username}:{password}\n",
            check=False,
            text=True,
            capture_output=True,
        )
    except OSError as error:
        raise AccountCreationError(
            f"Created {username!r}, but could not set its password ({error}). "
            f"The password remains locked; set it with: passwd {username}"
        ) from error
    if result.returncode:
        detail = result.stderr.strip() or result.stdout.strip() or "chpasswd failed without details"
        raise AccountCreationError(
            f"Created {username!r}, but could not set its password: {detail}. "
            f"The password remains locked; set it with: passwd {username}"
        )


def run(
    argv: Optional[Sequence[str]] = None,
    input_fn: Callable[[str], str] = input,
    getpass_fn: Callable[[str], str] = getpass.getpass,
) -> int:
    parser = argparse.ArgumentParser(description="Interactively create a local Linux user account.")
    parser.add_argument(
        "--dry-run",
        action="store_true",
        help="show the account settings without creating an account",
    )
    args = parser.parse_args(argv)

    if not sys.platform.startswith("linux"):
        print("This script supports Linux only.", file=sys.stderr)
        return 1
    if os.geteuid() != 0:
        print("Run this script as root (for example: sudo python3 useradd.py).", file=sys.stderr)
        return 1
    if shutil.which("useradd") is None or shutil.which("chpasswd") is None:
        print("Required commands useradd and chpasswd must be installed.", file=sys.stderr)
        return 1

    try:
        print("Create a local Linux account (a home directory will be created).")
        username = prompt_username(input_fn)
        full_name = input_fn("Full name (optional): ").strip()
        if ":" in full_name or any(ord(character) < 32 or ord(character) == 127 for character in full_name):
            raise AccountCreationError("Full name cannot contain a colon or control characters.")
        shell = prompt_shell(input_fn)
        password = prompt_password(getpass_fn)

        print("\nAccount summary")
        print(f"  Username: {username}")
        print(f"  Full name: {full_name or '(not set)'}")
        print(f"  Home directory: /home/{username}")
        print(f"  Login shell: {shell}")
        print("  Password: (hidden)")
        answer = input_fn("Create this account? [y/N]: ").strip().lower()
        if answer not in {"y", "yes"}:
            print("Cancelled; no account was created.")
            return 0

        create_account(username, full_name, shell, password, dry_run=args.dry_run)
        if not args.dry_run:
            print(f"Created account {username!r} with a home directory.")
        return 0
    except (AccountCreationError, KeyboardInterrupt) as error:
        if isinstance(error, KeyboardInterrupt):
            print("\nCancelled.", file=sys.stderr)
            return 130
        print(f"Error: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(run())