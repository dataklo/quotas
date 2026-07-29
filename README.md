# Quotas-Briefmonitor

Lokal betriebene Django-Anwendung für Testbrief-Scans. Phase 1 liefert Architektur, Datenmodell, Anmeldung und die vollständige Docker-/Betriebsbasis. NFS-Quellen werden ausschließlich lesend eingebunden; OCR, Import, Stempel- und Tracking-Pipelines folgen in den dafür vorgesehenen Phasen.

## Architektur

Nginx veröffentlicht allein den Heimnetz-Port und leitet an Gunicorn/Django weiter. Django nutzt PostgreSQL; Celery-Worker und Celery Beat verwenden Redis. Der Worker erhält `/mnt/nas/scan-in` und `/mnt/nas/scan-out` ausschließlich als Read-only-Mounts. Persistente Daten liegen unter `/var/lib/quotas-briefmonitor`; Secrets ausschließlich in `/opt/quotas-briefmonitor/.env` (Modus `0600`). Tesseract (Deutsch), Poppler, OpenCV und zxing-cpp laufen lokal im Anwendungsimage.

## Repository

```text
briefmonitor/       Django-Konfiguration, URLs, Celery, WSGI
app/                Domänenmodelle, Views, Management-Commands
templates/          deutsche Anmeldung und Dashboard
scripts/            Container-, Healthcheck- und Retention-Skripte
systemd/            Autostart-Unit
tests/              Phase-1- und Betriebssicherheitstests
briefmonitor.sh     zentrale Installation und Verwaltung
docker-compose.yml  sechs Produktionsdienste
Dockerfile          lokales OCR-/Web-Image
```

## Datenmodell

`Document` repräsentiert exakt eine unveränderte PDF und erzwingt SHA-256-Eindeutigkeit. `DocumentPage` enthält ihre Seiten; `LetterDocument` verbindet genau ein Primärdokument mit einem `Letter`. Weitere Modelle bilden Codes, getrennte Tracking-Kennung und Ereignisse, Eingangsstempel-Kandidaten, Quotas-Batches/-Positionen, Zeitleiste, revisionssicheres Audit und Importjobs ab. `received_at` ist bewusst optional und darf bei Eingang ausschließlich aus einem Eingangsstempel oder manueller Bestätigung stammen.

## Erstinstallation auf Ubuntu Minimal

Voraussetzungen: Ubuntu amd64/arm64, mindestens 20 GB frei, empfohlen 4 GB RAM sowie bereits eingehängte, lesbare NFS-Verzeichnisse `/mnt/nas/scan-in` und `/mnt/nas/scan-out`.

```bash
chmod +x briefmonitor.sh
sudo ./briefmonitor.sh install
```

Dieser eine Installationsbefehl prüft Ubuntu, Architektur, Zeit, DNS, Speicher und NFS, setzt `Europe/Berlin`, installiert Hostpakete sowie Docker aus dem offiziellen Docker-APT-Repository, erzeugt sichere Secrets, baut und startet alle Container, migriert, sammelt statische Dateien, legt den Administrator an und prüft Healthcheck und lokale OCR-Werkzeuge.

Nicht-interaktiv müssen mindestens Port, Benutzer und Passwort gesetzt sein:

```bash
sudo env BRIEFMONITOR_PORT=8080 BRIEFMONITOR_ADMIN_USER=admin \
  BRIEFMONITOR_ADMIN_PASSWORD='ein-langes-geheimes-passwort' \
  ./briefmonitor.sh install --non-interactive
```

## Betrieb

```bash
sudo /opt/quotas-briefmonitor/briefmonitor.sh status
sudo /opt/quotas-briefmonitor/briefmonitor.sh logs
sudo /opt/quotas-briefmonitor/briefmonitor.sh doctor
sudo /opt/quotas-briefmonitor/briefmonitor.sh backup
sudo /opt/quotas-briefmonitor/briefmonitor.sh restore /var/lib/quotas-briefmonitor/backups/DATEI.tar.gz
sudo /opt/quotas-briefmonitor/briefmonitor.sh update
```

Restore prüft die `.sha256`-Datei, erstellt ein Sicherheitsbackup und verlangt eine Bestätigung. Update erstellt zuerst ein Backup. Normales Uninstall bewahrt Daten; `--purge` verlangt zweimalige eindeutige Bestätigung. Beide Varianten verändern NFS niemals.

## Manuelle Docker-Kommandos und Administration

```bash
cd /opt/quotas-briefmonitor
sudo docker compose ps
sudo docker compose logs --tail=100 web worker beat
sudo docker compose exec web python manage.py ensure_admin
sudo docker compose exec web python manage.py migrate --noinput
```

## Backup und Restore

Backups enthalten PostgreSQL-Dump, restriktiv abgelegte Umgebung, Archiv, Medien, Compose-Konfiguration und Version. NFS-Originale werden nicht kopiert. Vor einem Restore empfiehlt sich zusätzlich eine externe Kopie von `/var/lib/quotas-briefmonitor/backups`. Die Rohdaten-Aufbewahrung für DHL ist über `TRACKING_RAW_RETENTION_DAYS` vorbereitet.

## Update von GitHub und Migration

In `/opt/quotas-briefmonitor/.env` werden das öffentliche GitHub-Repository und der
standardmäßig verwendete Branch beziehungsweise Tag konfiguriert:

```dotenv
BRIEFMONITOR_GITHUB_REPOSITORY=https://github.com/IHR-BENUTZER/quotas-briefmonitor.git
BRIEFMONITOR_GITHUB_REF=main
```

Danach aktualisiert ein einziger Befehl direkt von GitHub:

```bash
sudo /opt/quotas-briefmonitor/briefmonitor.sh update
```

Optional kann ein bestimmter Branch oder Release-Tag einmalig gewählt werden:

```bash
sudo /opt/quotas-briefmonitor/briefmonitor.sh update v1.2.0
```

Das Skript lädt den Git-Ref zunächst in ein temporäres Verzeichnis und prüft dort
die Pflichtdateien. Erst danach erstellt es ein vollständiges Sicherheitsbackup,
synchronisiert den Code ohne `.git` und `.env`, baut die Images einschließlich
aktueller Basisimages, migriert, sammelt statische Dateien, startet neu und wartet
auf `/healthz`. Ein Downloadfehler verändert die laufende Installation nicht.
Repository-URLs mit eingebetteten Zugangsdaten werden bewusst nicht akzeptiert,
damit keine GitHub-Tokens in Konfiguration oder Logs gelangen.

## Troubleshooting

* **NFS:** `findmnt -T /mnt/nas/scan-in`, `timeout 10 ls /mnt/nas/scan-in`; erst den Host-Mount reparieren, niemals Daten in Ersatzverzeichnisse importieren.
* **OCR:** `sudo docker compose exec worker tesseract --list-langs`; `deu` muss erscheinen.
* **PDF:** `sudo docker compose exec worker pdftoppm -v`.
* **Codes:** `sudo docker compose exec worker python -c 'import zxingcpp'`.
* **Tracking:** `doctor` zeigt nur an, ob Tracking konfiguriert ist, und gibt niemals den Schlüssel aus. Ein leerer Schlüssel deaktiviert Tracking.
* **Healthcheck:** liefert ausschließlich technische Boolesche Werte, keine fachlichen oder personenbezogenen Daten.

Die Anwendung ist nur für das lokale Heimnetz gedacht. Keine Portweiterleitung ohne zusätzliche Absicherung einrichten. UFW und Routerkonfiguration werden vom Skript nicht ungefragt verändert.
