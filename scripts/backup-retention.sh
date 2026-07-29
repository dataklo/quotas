#!/usr/bin/env bash
set -Eeuo pipefail
dir="${1:-/var/lib/quotas-briefmonitor/backups}"
# GFS-Näherung: alle Backups der letzten 7 Tage, danach je eines pro Woche/Monat.
find "$dir" -type f -name 'quotas-briefmonitor-*.tar.gz*' -mtime +190 -delete
find "$dir" -type f -name '*.tmp' -mtime +1 -delete
