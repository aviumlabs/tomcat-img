#!/usr/bin/env bash
# Copyright 2024, 2025, 2026 Michael Konrad 
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
#       http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.
# 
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
