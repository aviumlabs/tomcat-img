#!/usr/bin/env python
"""Run the tomcat-img unit tests without requiring pytest.

Usage:
    python3 tests/run_tests.py
"""
import os
import sys
import traceback

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from test_entrypoint import *  # noqa: F401,F403  (test_* functions)

TESTS = sorted(
    (name, obj)
    for name, obj in globals().items()
    if name.startswith("test_") and callable(obj)
)


def run():
    failures = 0
    for name, fn in TESTS:
        try:
            fn()
            print(f"PASS {name}")
        except Exception:  # noqa: BLE001
            failures += 1
            print(f"FAIL {name}")
            traceback.print_exc()
    print(f"\n{len(TESTS) - failures}/{len(TESTS)} tests passed")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(run())
