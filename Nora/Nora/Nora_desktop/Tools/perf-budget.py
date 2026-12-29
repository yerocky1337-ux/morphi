#!/usr/bin/env python3
"""Compare a flat metrics JSON object with inclusive limits in perf-budget.json."""
import argparse
import json
import math
import sys
from pathlib import Path

REQUIRED = {"build_seconds", "rebuild_200_ms", "rebuild_1000_ms",
            "append_ms", "update_ms", "peak_rss_mib"}


def unique(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise ValueError(f"duplicate metric {key}")
        result[key] = value
    return result


def read(path, required):
    values = json.loads(path.read_text(encoding="utf-8"), object_pairs_hook=unique)
    if not isinstance(values, dict):
        raise ValueError(f"{path}: expected JSON object")
    missing = required.difference(values)
    if missing:
        raise ValueError(f"{path}: missing {', '.join(sorted(missing))}")
    for key, value in values.items():
        if type(value) not in (int, float) or not math.isfinite(value) or value < 0:
            raise ValueError(f"{path}: invalid metric {key}")
    return values


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("metrics", type=Path)
    parser.add_argument("--budget", type=Path, default=Path(__file__).with_suffix(".json"))
    args = parser.parse_args()
    limits = read(args.budget, REQUIRED)
    actual = read(args.metrics, set(limits))
    failed = False
    for name, limit in limits.items():
        over = actual[name] > limit
        print("FAIL" if over else "PASS", name, actual[name], "limit", limit)
        failed |= over
    return int(failed)


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (ValueError, OSError, OverflowError) as error:
        print(error, file=sys.stderr)
        sys.exit(1)
