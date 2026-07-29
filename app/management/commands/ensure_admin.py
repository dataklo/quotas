import os

from django.contrib.auth import get_user_model
from django.core.management.base import BaseCommand, CommandError


class Command(BaseCommand):
    help = "Legt den Administrator idempotent aus Umgebungsvariablen an."

    def handle(self, *args, **options):
        username = os.getenv("DJANGO_ADMIN_USERNAME", "").strip()
        password = os.getenv("DJANGO_ADMIN_PASSWORD", "")
        email = os.getenv("DJANGO_ADMIN_EMAIL", "").strip()
        if not username or not password:
            raise CommandError("DJANGO_ADMIN_USERNAME und DJANGO_ADMIN_PASSWORD sind erforderlich.")
        user, created = get_user_model().objects.get_or_create(username=username, defaults={"email": email, "is_staff": True, "is_superuser": True})
        if created:
            user.set_password(password)
            user.save()
            self.stdout.write(self.style.SUCCESS("Administrator wurde angelegt."))
        else:
            changed = False
            if not user.is_staff or not user.is_superuser:
                user.is_staff = user.is_superuser = True
                changed = True
            if os.getenv("DJANGO_ADMIN_FORCE_PASSWORD_CHANGE", "false").lower() == "true":
                user.set_password(password)
                changed = True
            if changed:
                user.save()
            self.stdout.write("Administrator ist bereits vorhanden.")
