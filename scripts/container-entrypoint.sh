#!/usr/bin/env bash
set -Eeuo pipefail
if [[ "${1:-}" == "gunicorn" ]]; then
  python manage.py migrate --noinput
  python manage.py collectstatic --noinput
fi
exec "$@"
