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
# Build the image, run it with volumes, and verify runtime behavior that
# static tests cannot catch:
#   1. Tomcat boots via entrypoint.sh (catalina.sh run)
#   2. Secret files under /opt/secrets are 0600, not 0644
#   3. The Manager text interface responds on loopback (valve allows 127.0.0.1)
#   4. The RemoteAddrValve blocks cross-host (non-loopback) access by default
#
# The Manager credentials are read from the read-write config at
# /opt/secrets/tomcat.conf (rpauser + rpapass point at the password files).
#
# Usage:
#   ./tests/run_runtime.sh [-t TAG]
set -euo pipefail

TAG="${1:-aviumlabs/tomcat:${GITHUB_REF_NAME:-main}-alpine}"
CONTAINER="ap1"

# Load ports/instance name from .env if present so the published ports and the
# container's environment come from the file (falling back to the defaults
# below when .env is absent or a value is unset).
if [ -f .env ]; then
  set -a
  # shellcheck disable=SC1091
  . .env
  set +a
fi

SECURE_PORT="${TC_SECURE_PORT:-8443}"
NON_SECURE_PORT="${TC_NON_SECURE_PORT:-8090}"
FQDN="${TC_HOSTNAME_FQDN:-ap1.aviumlabs.test}"

# REMOTE_ADDR_ALLOW is loaded from .env (first run) so the RemoteAddrValve bakes
# the allow list into manager.xml. It must include the bridge network so the
# Manager is reachable from the test host.

# Clean up any previous container/volumes from an earlier run.
docker rm -f "${CONTAINER}" >/dev/null 2>&1 || true
for v in ${TC_NAME}_tc_secrets ${TC_NAME}_tc_backup ${TC_NAME}_tc_inst_logs ${TC_NAME}_tc_inst_conf ${TC_NAME}_tc_inst_webapps; do
  docker volume rm "${v}" >/dev/null 2>&1 || true
done

echo "==> Building image: ${TAG}"
docker build --pull -t "${TAG}" .

echo "==> Starting container ${CONTAINER} (hostname ${FQDN})"
docker run -d \
  --name "${CONTAINER}" \
  --env-file .env \
  -e TC_HOSTNAME_FQDN="${FQDN}" \
  -p "${TC_NON_SECURE_PORT}:${TC_NON_SECURE_PORT}" \
  -p "${TC_SECURE_PORT}:${TC_SECURE_PORT}" \
  -v ${TC_NAME}_tc_secrets:/opt/secrets \
  -v ${TC_NAME}_tc_backup:/opt/backup \
  -v ${TC_NAME}_tc_inst_logs:/opt/tomcat/instances/${TC_INSTANCE_NAME}/logs \
  -v ${TC_NAME}_tc_inst_conf:/opt/tomcat/instances/${TC_INSTANCE_NAME}/conf \
  -v ${TC_NAME}_tc_inst_webapps:/opt/tomcat/instances/${TC_INSTANCE_NAME}/webapps \
  "${TAG}"

echo "==> Waiting for Tomcat to start (timeout 60s)"
for _ in $(seq 1 30); do
  if docker logs "${CONTAINER}" 2>/dev/null | grep -qi "Server startup"; then
    echo "    Tomcat started."
    break
  fi
  sleep 2
done

echo "==> Tomcat startup logs"
docker logs "${CONTAINER}" || true

# The Manager text interface listens on the non-secure port (8090) by default.
HTTP_PORT="${TC_NON_SECURE_PORT}"

# http_code <URL>
# Run curl inside the container and return the HTTP status code. The URL is
# passed as an argument to the inner shell so the port is expanded by the outer
# shell (avoiding the nested single-quote/quoting pitfalls of inline curl).
http_code() {
  docker exec "${CONTAINER}" sh -c 'curl -s -o /dev/null -w "%{http_code}" "$1"' _ "$1"
}

echo
echo "==> [1/4] Manager text interface responds on loopback (port ${HTTP_PORT})"
# Use 127.0.0.1 explicitly: the valve allows loopback, so this returns 401
# (auth required) rather than 403 (blocked).
for _ in $(seq 1 15); do
  HTTP_CODE="$(http_code "http://127.0.0.1:${HTTP_PORT}/manager/text/list")"
  echo "    http://127.0.0.1:${HTTP_PORT}/manager/text/ (loopback) -> ${HTTP_CODE}"
  case "${HTTP_CODE}" in
    401|400|200) break ;;
    403)         echo "    FAIL: loopback access was blocked by the valve (loopback should be allowed)"; exit 1 ;;
    *)           sleep 2 ;;
  esac
done
if [ "${HTTP_CODE}" = "403" ]; then
  echo "    FAIL: loopback access was blocked by the valve (loopback should be allowed)"; exit 1
fi
if [ -z "${HTTP_CODE}" ]; then
  echo "    FAIL: Manager did not respond on loopback"; exit 1
fi

echo "==> [2/4] Secret files are 0600 (not 0644)"
echo "    $(docker exec "${CONTAINER}" sh -c 'stat -c "%a %n" /opt/secrets/tomcat.conf /opt/secrets/rpauser.pass' 2>/dev/null || echo "missing")"
if ! docker exec "${CONTAINER}" sh -c 'stat -c "%a" /opt/secrets/tomcat.conf /opt/secrets/rpauser.pass' 2>/dev/null | grep -q '^600$'; then
  echo "    FAIL: secret files are not 0600"
  exit 1
fi

echo "==> [3/4] RemoteAddrValve blocks cross-host access (default loopback-only)"
HOST_IP="$(docker exec "${CONTAINER}" sh -c 'ip -4 addr show | grep inet | grep -v 127.0.0.1 | grep -oE "[0-9.]+" | head -1')"
HTTP_CODE="$(http_code "http://${HOST_IP}:${HTTP_PORT}/manager/text/list")"
echo "    http://${HOST_IP}:${HTTP_PORT}/manager/text/ (container IP) -> ${HTTP_CODE}"
if [ "${HTTP_CODE}" = "200" ]; then
  echo "    FAIL: cross-host access was NOT blocked (valve not restricting)"
  exit 1
fi

echo "==> [4/4] Cleaning up container and volumes"
docker rm -f "${CONTAINER}"
for v in ${TC_NAME}_tc_secrets ${TC_NAME}_tc_backup ${TC_NAME}_tc_inst_logs ${TC_NAME}_tc_inst_conf ${TC_NAME}_tc_inst_webapps; do
  docker volume rm "${v}" >/dev/null 2>&1 || true
done

echo "==> Runtime verification complete"
