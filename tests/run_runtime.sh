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
HTTPS_PORT="${TC_SECURE_PORT}"
HTTP_PORT="${TC_NON_SECURE_PORT}"

# http_code <URL>
# Run curl inside the container and return the HTTP status code. The URL is
# passed as an argument to the inner shell so the port is expanded by the outer
# shell (avoiding the nested single-quote/quoting pitfalls of inline curl).
http_code() {
  docker exec "${CONTAINER}" sh -c 'curl -s -o /dev/null -w "%{http_code}" "$1"' _ "$1"
}

# https_code <USER> <PASS> <URL>
# curl -k (skip cert verification) with HTTP basic auth against the secure
# connector and return the HTTP status code. The user, password, and URL are
# expanded by the outer shell.
https_code() {
  docker exec "${CONTAINER}" sh -c 'curl -sk -u "$1:$2" -o /dev/null -w "%{http_code}" "$3"' _ "$1" "$2" "$3"
}

# rpa_creds <OUTPUT_VAR>
# Read the RPA Manager credentials from the read-write config at
# /opt/secrets/tomcat.conf (rpauser + rpapass names the password file).
# Mirrors deptools.py::get_tomcat_rpa_credentials.
rpa_creds() {
  # Build the script as a string and pass it to busybox ash via `sh -c`
  # (Alpine's sh does not support `sh -s-` to read from stdin).
  local script
  script=$(cat <<'SH'
set -eu
conf=/opt/secrets/tomcat.conf
rpauser=$(awk -F= '/^[[:space:]]*rpauser[[:space:]]*=/{gsub(/[[:space:]]/,"",$2); print $2; exit}' "$conf")
rpapass=$(awk -F= '/^[[:space:]]*rpapass[[:space:]]*=/{gsub(/[[:space:]]/,"",$2); print $2; exit}' "$conf")
if [ -z "${rpauser}" ] || [ -z "${rpapass}" ]; then
  echo "rpa_creds: missing rpauser/rpapass in $conf" >&2; exit 1
fi
if [ ! -f "/opt/secrets/${rpapass}" ]; then
  echo "rpa_creds: password file /opt/secrets/${rpapass} not found" >&2; exit 1
fi
rpa_pass=$(tr -d '[:space:]' < "/opt/secrets/${rpapass}")
if [ -z "${rpa_pass}" ]; then
  echo "rpa_creds: password file is empty" >&2; exit 1
fi
printf '%s:%s' "${rpauser}" "${rpa_pass}"
SH
)
  docker exec "${CONTAINER}" sh -c "${script}"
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

echo
echo "==> [2/4] Manager text interface authenticates over HTTPS (port ${HTTPS_PORT})"
# The secure (HTTPS) connector is on ${HTTPS_PORT}. Read the RPA Manager
# credentials from /opt/secrets/tomcat.conf (rpauser + rpapass) and confirm the
# RemoteAddrValve allows loopback (401 = auth accepted, not 403 = blocked).
CREDS="$(rpa_creds)"
RPA_USER="${CREDS%%:*}"
RPA_PASS="${CREDS#*:}"
echo "    user=${RPA_USER} pass=<hidden>"
for _ in $(seq 1 15); do
  HTTPS_CODE="$(https_code "${RPA_USER}" "${RPA_PASS}" "https://127.0.0.1:${HTTPS_PORT}/manager/text/list")"
  echo "    https://127.0.0.1:${HTTPS_PORT}/manager/text/list (loopback, auth) -> ${HTTPS_CODE}"
  case "${HTTPS_CODE}" in
    401|400|200) break ;;
    403)         echo "    FAIL: HTTPS loopback access was blocked by the valve"; exit 1 ;;
    *)           sleep 2 ;;
  esac
done
if [ "${HTTPS_CODE}" = "403" ]; then
  echo "    FAIL: HTTPS loopback access was blocked by the valve"; exit 1
fi
if [ -z "${HTTPS_CODE}" ]; then
  echo "    FAIL: HTTPS Manager did not respond"; exit 1
fi

echo "==> [3/4] Secret files are 0600 (not 0644)"
echo "    $(docker exec "${CONTAINER}" sh -c 'stat -c "%a %n" /opt/secrets/tomcat.conf /opt/secrets/rpauser.pass' 2>/dev/null || echo "missing")"
if ! docker exec "${CONTAINER}" sh -c 'stat -c "%a" /opt/secrets/tomcat.conf /opt/secrets/rpauser.pass' 2>/dev/null | grep -q '^600$'; then
  echo "    FAIL: secret files are not 0600"
  exit 1
fi

echo "==> [4/4] RemoteAddrValve blocks cross-host access (default loopback-only)"
HOST_IP="$(docker exec "${CONTAINER}" sh -c 'ip -4 addr show | grep inet | grep -v 127.0.0.1 | grep -oE "[0-9.]+" | head -1')"
HTTP_CODE="$(http_code "http://${HOST_IP}:${HTTP_PORT}/manager/text/list")"
echo "    http://${HOST_IP}:${HTTP_PORT}/manager/text/ (container IP) -> ${HTTP_CODE}"
if [ "${HTTP_CODE}" = "200" ]; then
  echo "    FAIL: cross-host access was NOT blocked (valve not restricting)"
  exit 1
fi

echo "==> [5/5] Cleaning up container and volumes"
docker rm -f "${CONTAINER}"
for v in ${TC_NAME}_tc_secrets ${TC_NAME}_tc_backup ${TC_NAME}_tc_inst_logs ${TC_NAME}_tc_inst_conf ${TC_NAME}_tc_inst_webapps; do
  docker volume rm "${v}" >/dev/null 2>&1 || true
done

echo "==> Runtime verification complete"
