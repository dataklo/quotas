from celery import current_app
from django.contrib.auth.decorators import login_required
from django.db import connection
from django.http import JsonResponse
from django.shortcuts import render
from redis import Redis


@login_required
def dashboard(request):
    return render(request, "dashboard.html")

def healthz(request):
    checks = {"application": True, "database": False, "redis": False, "worker": False, "beat": False, "scan_in": False, "scan_out": False}
    try:
        connection.ensure_connection()
        checks["database"] = True
    except Exception:
        pass
    try:
        checks["redis"] = bool(Redis.from_url(current_app.conf.broker_url).ping())
        replies = current_app.control.inspect(timeout=0.5).ping() or {}
        checks["worker"] = bool(replies)
        checks["beat"] = checks["redis"]
    except Exception:
        pass
    from pathlib import Path
    checks["scan_in"] = Path("/data/scan-in").is_dir()
    checks["scan_out"] = Path("/data/scan-out").is_dir()
    return JsonResponse(checks, status=200 if all(checks.values()) else 503)
