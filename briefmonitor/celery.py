import os

from celery import Celery

os.environ.setdefault("DJANGO_SETTINGS_MODULE", "briefmonitor.settings")
app = Celery("briefmonitor")
app.config_from_object("django.conf:settings", namespace="CELERY")
app.autodiscover_tasks()
