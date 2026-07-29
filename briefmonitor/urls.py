from django.contrib import admin
from django.contrib.auth.views import LoginView, LogoutView
from django.urls import path

from app.views import dashboard, healthz

urlpatterns = [
    path("admin/", admin.site.urls), path("", dashboard, name="dashboard"),
    path("anmeldung/", LoginView.as_view(template_name="registration/login.html"), name="login"),
    path("abmeldung/", LogoutView.as_view(), name="logout"), path("healthz", healthz, name="healthz"),
]
