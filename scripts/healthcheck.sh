#!/usr/bin/env bash
set -Eeuo pipefail
curl --fail --silent --show-error "http://127.0.0.1:${BRIEFMONITOR_PORT:-8080}/healthz" | jq -e '.application and .database and .redis and .worker and .beat and .scan_in and .scan_out' >/dev/null
