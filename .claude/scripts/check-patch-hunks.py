#!/usr/bin/env python3
"""Check unified-diff hunk line counts in OpenWrt quilt/git patch files.

GNU patch 2.8 (and git apply) silently truncate a hunk whose header count is
too small and still return 0. This validator parses each hunk using its
declared old/new line counts and fails if the following line is still a
diff line (+/-/space), or if the hunk ends before its declared counts.

Usage:
  check-patch-hunks.py [--staged] [FILE_OR_DIR ...]
  --staged  check staged *.patch files in the current git index
Exit code: 0 all valid, 1 at least one malformed patch, 2 usage error.
"""
import os
import re
import subprocess
import sys

HUNK = re.compile(r"^@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@")


def check_text(text):
    """Return list of (line_no, message) errors for one patch text."""
    lines = text.split("\n")
    errs = []
    i = 0
    n = len(lines)
    while i < n:
        m = HUNK.match(lines[i])
        if not m:
            i += 1
            continue
        old = int(m.group(2)) if m.group(2) is not None else 1
        new = int(m.group(4)) if m.group(4) is not None else 1
        start = i + 1
        j = start
        oc = nc = 0
        while j < n and (oc < old or nc < new):
            l = lines[j]
            if l.startswith("\\"):
                pass  # "\ No newline at end of file"
            elif l.startswith("-"):
                oc += 1
            elif l.startswith("+"):
                nc += 1
            elif l.startswith(" ") or l == "":
                oc += 1
                nc += 1
            else:
                errs.append((start, "hunk ends early at line %d (declared -%d +%d, got -%d +%d): %r"
                             % (j + 1, old, new, oc, nc, l[:40])))
                break
            j += 1
        else:
            if (oc, nc) != (old, new):
                errs.append((start, "hunk ends early at EOF (declared -%d +%d, got -%d +%d)"
                             % (old, new, oc, nc)))
        # Anything diff-like right after the declared counts means the header
        # under-counts (the next file header starts with '--- ' followed by '+++ ').
        if j < n and lines[j].startswith(("+", "-", " ")) and lines[j] != "":
            nxt = lines[j]
            is_file_header = (nxt.startswith("--- ") and j + 1 < n and lines[j + 1].startswith("+++ "))
            is_mail_sig = nxt == "-- "  # git format-patch trailer
            if not is_file_header and not is_mail_sig:
                errs.append((start, "extra line after hunk (header under-counts): %r" % nxt[:60]))
        i = j
    return errs


def check_file(path, text=None):
    if text is None:
        with open(path, "r", encoding="utf-8", errors="surrogateescape") as f:
            text = f.read()
    if "GIT binary patch" in text or "Binary files " in text:
        # Binary patches carry no source hunks to count; skip.
        pass
    errs = check_text(text)
    for line_no, msg in errs:
        print("%s:%d: %s" % (path, line_no, msg), file=sys.stderr)
    return not errs


def walk_patch_files(paths):
    for p in paths:
        if os.path.isdir(p):
            for root, _dirs, files in os.walk(p):
                for fn in sorted(files):
                    if fn.endswith(".patch") or ".patch." in fn:
                        yield os.path.join(root, fn)
        elif os.path.isfile(p):
            yield p


def staged_patch_files():
    try:
        out = subprocess.check_output(
            ["git", "diff", "--cached", "--name-only", "--diff-filter=ACM", "--", "*.patch"],
            text=True)
    except subprocess.CalledProcessError:
        return []
    return [x for x in out.splitlines() if x.strip()]


def main(argv):
    staged = False
    args = []
    for a in argv:
        if a == "--staged":
            staged = True
        elif a in ("-h", "--help"):
            print(__doc__.strip())
            return 0
        else:
            args.append(a)
    if not staged and not args:
        print("usage: check-patch-hunks.py [--staged] FILE_OR_DIR ...", file=sys.stderr)
        return 2
    ok = True
    if staged:
        for p in staged_patch_files():
            try:
                text = subprocess.check_output(["git", "show", ":" + p], text=True,
                                               errors="surrogateescape")
            except subprocess.CalledProcessError:
                continue
            if not check_file(p, text):
                ok = False
    for p in walk_patch_files(args):
        if not check_file(p):
            ok = False
    if not ok:
        print("check-patch-hunks: malformed hunk header(s) found", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
