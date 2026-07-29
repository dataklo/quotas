from django.contrib import admin

from .models import Document, ImportJob, Letter

admin.site.register([Document, Letter, ImportJob])
