#!/usr/bin/env python3
"""Build the pg_restore --use-list file for restore.sh (item 7.1).

A dump of a Supabase-style database holds the entry that creates schema "public"; every target already has it, so
restoring that one entry would error. Instead of tolerating errors, this script removes ONLY that entry from the
dump's table of contents and the restore then runs atomically with --exit-on-error.
Usage: restore-toc.py <pg_restore --list output> <output list file>
Exact selection: a line is dropped only if it matches `<id>; <oid> <oid> SCHEMA - public <owner>` field for field
(no substring or pattern search on free text). At most one such line may exist, otherwise exit 1. All other lines,
including comments (';' lines), are copied unchanged. Exit 0 on success, 1 on refusal, 2 on usage.
"""
import sys


def is_public_schema_entry(line: str) -> bool:
    f = line.rstrip("\r\n").split(" ")
    if len(f) != 6 or not f[0].endswith(";"):
        return False
    return f[0][:-1].isdigit() and f[1].isdigit() and f[2].isdigit() and f[3] == "SCHEMA" and f[4] == "-" and f[5] == "public"


def is_public_schema_entry_with_owner(line: str) -> bool:
    f = line.rstrip("\r\n").split(" ")
    if len(f) != 7 or not f[0].endswith(";"):
        return False
    return f[0][:-1].isdigit() and f[1].isdigit() and f[2].isdigit() and f[3] == "SCHEMA" and f[4] == "-" and f[5] == "public" and f[6] != ""


def main(src: str, dst: str) -> int:
    with open(src, encoding="utf-8", errors="strict") as fh:
        lines = fh.readlines()
    out, dropped = [], 0
    for ln in lines:
        if is_public_schema_entry(ln) or is_public_schema_entry_with_owner(ln):
            dropped += 1
            continue
        out.append(ln if ln.endswith("\n") else ln + "\n")
    if dropped > 1:
        print(f"refusing: {dropped} schema public entries in the table of contents", file=sys.stderr)
        return 1
    with open(dst, "w", encoding="utf-8") as fh:
        fh.writelines(out)
    print(f"public schema entries removed: {dropped}")
    return 0


if __name__ == "__main__":
    if len(sys.argv) != 3:
        print("usage: restore-toc.py <toc> <list>", file=sys.stderr)
        sys.exit(2)
    sys.exit(main(sys.argv[1], sys.argv[2]))
