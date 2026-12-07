#!/usr/bin/env python3
"""Check the migration folders: migrations/<service>/V<n>__<description>.sql.

- every service folder exists, starts with V1__baseline.sql, has unique versions and non-empty files;
- a migration touches only the tables of its service (prefix identity_, workspace_, ... or the shared gocommon tables
  async_tasks / audit_outbox where the service has them) and never REFERENCES a table of another service.
  V1__baseline.sql is generated from the legacy history and is not read;
- migrations/legacy (V1..V95 of the shared database) is frozen and not read.

    scripts/check-migrations.py [migrations-dir]       default: ../migrations next to this script
"""
import os
import re
import sys

SERVICES = ["identity", "workspace", "finance", "billing", "integration", "calendar", "dictionary", "courier", "audit", "chess"]
# service -> shared tables it has a copy of (the prefix audit_ makes audit_outbox the table of the audit service itself)
SHARED = {
    "identity": {"audit_outbox"}, "workspace": {"audit_outbox"}, "finance": {"audit_outbox"}, "billing": {"audit_outbox"},
    "dictionary": {"audit_outbox", "async_tasks"}, "audit": {"async_tasks"}, "chess": {"audit_outbox"},
}
ALL_SHARED = {"audit_outbox", "async_tasks"}
SQL_CONTEXT = re.compile(
    r"(?is)\b(?:from|join|into|update|table|references|truncate|exists\s+table|on)\s+(?:only\s+)?(?:if\s+(?:not\s+)?exists\s+)?"
    r"((?:" + "|".join(SERVICES) + r")_[a-z0-9_]+|audit_outbox|async_tasks)\b"
)


def strip_sql_comments(text):
    return re.sub(r"--[^\n]*", "", text)


def check(root):
    problems = []
    for svc in SERVICES:
        d = os.path.join(root, svc)
        if not os.path.isdir(d):
            problems.append(f"migrations/{svc}: folder missing")
            continue
        versions = {}
        for f in sorted(os.listdir(d)):
            m = re.fullmatch(r"V(\d+)__[A-Za-z0-9_]+\.sql", f)
            if not m:
                problems.append(f"migrations/{svc}/{f}: name must be V<version>__<description>.sql")
                continue
            v = int(m.group(1))
            if v in versions:
                problems.append(f"migrations/{svc}/{f}: version {v} is also {versions[v]}")
            versions[v] = f
            text = open(os.path.join(d, f), encoding="utf-8").read()
            if not text.strip():
                problems.append(f"migrations/{svc}/{f}: empty")
            if v == 1:
                continue
            code = strip_sql_comments(text)
            for t in SQL_CONTEXT.finditer(code):
                table = t.group(1)
                if table in ALL_SHARED:
                    if table not in SHARED.get(svc, set()):
                        problems.append(f"migrations/{svc}/{f}: {svc} has no table {table}")
                    continue
                owner = table.split("_", 1)[0]
                if owner != svc:
                    line = code[: t.start()].count("\n") + 1
                    problems.append(f"migrations/{svc}/{f}:{line}: touches {table}, owned by {owner}")
        if 1 not in versions or versions[1] != "V1__baseline.sql":
            problems.append(f"migrations/{svc}: V1__baseline.sql missing")
    return problems


def main():
    root = sys.argv[1] if len(sys.argv) > 1 else os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "migrations")
    problems = check(root)
    for p in problems:
        print(p)
    if problems:
        print(f"\n{len(problems)} problem(s) in the migration folders.", file=sys.stderr)
        return 1
    print("ok: migration folders")
    return 0


if __name__ == "__main__":
    sys.exit(main())
