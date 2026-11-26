#!/usr/bin/env bash
# Build the tomcat-img parent image and run its unit tests.
#
# Usage:
#   ./tests/build.sh [-t TAG]
#
# Builds aviumlabs/tomcat:<TAG>-alpine and runs tests/test_entrypoint.py.
set -euo pipefail

TAG="${1:-9.0.123}"

echo "==> Building tomcat image: aviumlabs/tomcat:${TAG}-alpine"
docker build --pull --no-cache \
  -t aviumlabs/tomcat:${TAG}-alpine \
  .

echo "==> Running unit tests"
python3 tests/run_tests.py

echo "==> Build complete"
