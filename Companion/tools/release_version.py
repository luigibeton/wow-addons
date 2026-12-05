#!/usr/bin/env python3
"""Print the launcher version after checking it against the latest published release."""
import re
import subprocess
import sys


MAIN = "Companion/app/main.go"
VERSION = r"(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)"
DECLARATION = re.compile(r'^const Version = "(' + VERSION + r')"$', re.M)


def git(*args):
    return subprocess.check_output(["git", *args], text=True)


def version(text):
    return tuple(map(int, text.split(".")))


def tag_version(tag):
    if not re.fullmatch("v" + VERSION, tag):
        sys.exit(f"Invalid release tag: {tag}")
    return version(tag[1:])


def main(tag, previous_tag):
    if tag_version(tag) <= tag_version(previous_tag):
        sys.exit(f"Release tag {tag} must be newer than {previous_tag}")
    current_source = git("show", f"HEAD:{MAIN}")
    previous_source = git("show", f"refs/tags/{previous_tag}:{MAIN}")
    current = DECLARATION.search(current_source)
    previous = DECLARATION.search(previous_source)
    if not current or not previous:
        sys.exit(f"Invalid launcher version declaration in {MAIN}")

    changed = DECLARATION.sub("", current_source) != DECLARATION.sub("", previous_source)
    changed = changed or bool(git(
        "diff", "--name-only", f"refs/tags/{previous_tag}", "HEAD", "--",
        "Companion/app/", f":(exclude,literal){MAIN}", ":(exclude,glob)Companion/app/**/*_test.go",
    ))
    new, old = current[1], previous[1]
    if version(new) < version(old):
        sys.exit(f"Launcher version cannot decrease from {old} to {new}")
    if changed and new == old:
        sys.exit(f"Launcher code changed since {previous_tag}; bump its version above {old}")
    if not changed and new != old:
        sys.exit(f"Launcher code is unchanged since {previous_tag}; keep its version at {old}")
    print(new)


if __name__ == "__main__":
    main(*sys.argv[1:])
