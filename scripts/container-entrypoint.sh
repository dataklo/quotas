#!/usr/bin/env bash
set -Eeuo pipefail
if [[ "${1:-}" == "gunicorn" ]]; then
  # Phase-1-Modelle ohne veröffentlichte Migration werden beim ersten Start
  # angelegt; veröffentlichte Migrationen späterer Versionen laufen normal.
  python manage.py migrate --noinput --run-syncdb
  python manage.py collectstatic --noinput
fi
exec "$@"
