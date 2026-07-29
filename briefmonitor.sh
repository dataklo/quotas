#!/usr/bin/env bash
set -Eeuo pipefail

readonly APP_DIR=/opt/quotas-briefmonitor DATA_DIR=/var/lib/quotas-briefmonitor
readonly LOG_FILE=/var/log/quotas-briefmonitor-install.log UNIT=/etc/systemd/system/quotas-briefmonitor.service
SOURCE_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
NON_INTERACTIVE=false

timestamp() { date '+%Y-%m-%d %H:%M:%S'; }
log() { printf '[%s] %s\n' "$(timestamp)" "$*" | tee -a "$LOG_FILE"; }
die() { log "FEHLER: $*"; exit 1; }
on_error() { local rc=$?; log "FEHLER in Zeile $1 (Code $rc). Daten wurden nicht gelöscht."; exit "$rc"; }
trap 'on_error $LINENO' ERR

usage() { cat <<'EOF'
Quotas-Briefmonitor – Installation und Verwaltung
Verwendung: sudo ./briefmonitor.sh BEFEHL [OPTION]
  install [--non-interactive]  Installieren/erneut konfigurieren
  update [GIT-REF]              Update direkt aus dem konfigurierten GitHub-Repository
  start | stop | restart | status | logs | backup | doctor
  restore DATEI [--non-interactive]
  uninstall [--purge]
EOF
}
require_root() { [[ $EUID -eq 0 ]] || die "Dieser Befehl muss mit sudo ausgeführt werden."; touch "$LOG_FILE"; chmod 600 "$LOG_FILE"; }
compose() { docker compose --project-directory "$APP_DIR" "$@"; }
env_value() {
  local key=$1 file=${2:-$APP_DIR/.env}
  [[ -r $file ]] || return 1
  sed -n "s/^${key}=//p" "$file" | tail -n 1
}
github_repository_for_install() {
  local repository=${BRIEFMONITOR_GITHUB_REPOSITORY:-}
  [[ -n $repository ]] || repository=$(git -C "$SOURCE_DIR" remote get-url origin 2>/dev/null || true)
  [[ $repository =~ ^https://github\.com/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+(\.git)?$ ]] && printf '%s' "$repository"
}
check_nfs() {
  local path target fstype opts
  for path in /mnt/nas/scan-in /mnt/nas/scan-out; do
    [[ -d $path ]] || die "Das NFS-Verzeichnis $path ist nicht erreichbar. Bitte zuerst die NFS-Freigabe einhängen und die Installation anschließend erneut ausführen."
    target=$(findmnt -T "$path" -n -o TARGET 2>/dev/null || true); fstype=$(findmnt -T "$path" -n -o FSTYPE 2>/dev/null || true); opts=$(findmnt -T "$path" -n -o OPTIONS 2>/dev/null || true)
    [[ -n $target && ( $target == "$path" || $fstype == nfs* ) ]] || die "Das Verzeichnis $path liegt nicht auf einem erkannten NFS-Mountpoint."
    [[ -r $path ]] && timeout 10 stat "$path" >/dev/null && timeout 10 ls -A "$path" >/dev/null || die "Das NFS-Verzeichnis $path ist nicht lesbar."
    if [[ ,$opts, != *,ro,* ]]; then log "WARNUNG: Der Host-Mount $path ist schreibbar; Containerzugriff bleibt strikt read-only."; fi
  done
}
check_system() {
  [[ -r /etc/os-release ]] || die "Betriebssystem konnte nicht ermittelt werden."
  # shellcheck disable=SC1091
  source /etc/os-release; [[ ${ID:-} == ubuntu ]] || die "Unterstützt wird ausschließlich Ubuntu."
  case "$(dpkg --print-architecture)" in amd64|arm64) ;; *) die "Nicht unterstützte Architektur.";; esac
  local kb; kb=$(awk '/MemTotal/{print $2}' /proc/meminfo); (( kb >= 4000000 )) || log "WARNUNG: Weniger als 4 GB RAM verfügbar."
  timedatectl set-timezone Europe/Berlin
  timedatectl show -p NTPSynchronized --value 2>/dev/null | grep -q true || log "WARNUNG: Systemzeit ist noch nicht als NTP-synchron gemeldet."
  getent hosts download.docker.com >/dev/null || die "DNS/Internetverbindung zu download.docker.com fehlt."
}
install_packages() {
  export DEBIAN_FRONTEND=noninteractive
  apt-get update -qq
  apt-get install -y ca-certificates curl gnupg git jq openssl nfs-common util-linux coreutils rsync unattended-upgrades
  if ! command -v docker >/dev/null || ! docker compose version >/dev/null 2>&1; then
    install -m 0755 -d /etc/apt/keyrings
    curl --fail --silent --show-error --location https://download.docker.com/linux/ubuntu/gpg -o /tmp/docker.asc
    gpg --dearmor --yes -o /etc/apt/keyrings/docker.gpg /tmp/docker.asc; chmod a+r /etc/apt/keyrings/docker.gpg; rm -f /tmp/docker.asc
    # shellcheck disable=SC1091
    source /etc/os-release
    printf 'deb [arch=%s signed-by=/etc/apt/keyrings/docker.gpg] https://download.docker.com/linux/ubuntu %s stable\n' "$(dpkg --print-architecture)" "$VERSION_CODENAME" >/etc/apt/sources.list.d/docker.list
    apt-get update -qq; apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
  fi
  systemctl enable --now docker; docker version >/dev/null; docker compose version >/dev/null
}
read_config() {
  local pass2 answer
  if $NON_INTERACTIVE; then
    PORT=${BRIEFMONITOR_PORT:-}; ADMIN_USER=${BRIEFMONITOR_ADMIN_USER:-}; ADMIN_PASSWORD=${BRIEFMONITOR_ADMIN_PASSWORD:-}
    [[ -n $PORT && -n $ADMIN_USER && -n $ADMIN_PASSWORD ]] || die "Nicht-interaktiv sind BRIEFMONITOR_PORT, BRIEFMONITOR_ADMIN_USER und BRIEFMONITOR_ADMIN_PASSWORD Pflicht."
    NAME=${BRIEFMONITOR_NAME:-Quotas-Briefmonitor}; ADMIN_EMAIL=${BRIEFMONITOR_ADMIN_EMAIL:-}; TRACKING=${BRIEFMONITOR_TRACKING_ENABLED:-false}; DHL_KEY=${BRIEFMONITOR_DHL_API_KEY:-}; TIME1=${BRIEFMONITOR_TRACKING_TIME_1:-06:00}; TIME2=${BRIEFMONITOR_TRACKING_TIME_2:-18:00}
  else
    read -r -p 'Anzeigename [Quotas-Briefmonitor]: ' NAME; NAME=${NAME:-Quotas-Briefmonitor}
    read -r -p 'Web-Port [8080]: ' PORT; PORT=${PORT:-8080}; read -r -p 'Administrator [admin]: ' ADMIN_USER; ADMIN_USER=${ADMIN_USER:-admin}; read -r -p 'Administrator-E-Mail (optional): ' ADMIN_EMAIL
    while :; do read -r -s -p 'Administrator-Passwort: ' ADMIN_PASSWORD; printf '\n'; read -r -s -p 'Passwort wiederholen: ' pass2; printf '\n'; [[ -n $ADMIN_PASSWORD && $ADMIN_PASSWORD == "$pass2" ]] && break; printf 'Passwörter stimmen nicht überein.\n'; done
    read -r -p 'DHL-Tracking aktivieren? [j/N]: ' answer; [[ $answer =~ ^[jJyY]$ ]] && TRACKING=true || TRACKING=false; DHL_KEY=""; $TRACKING && { read -r -s -p 'DHL-API-Key (leer = deaktiviert): ' DHL_KEY; printf '\n'; }
    read -r -p 'Erste Trackingzeit [06:00]: ' TIME1; TIME1=${TIME1:-06:00}; read -r -p 'Zweite Trackingzeit [18:00]: ' TIME2; TIME2=${TIME2:-18:00}
  fi
  [[ $PORT =~ ^[0-9]+$ ]] && (( PORT > 0 && PORT < 65536 )) || die "Ungültiger Web-Port."
  [[ $TIME1 =~ ^([01][0-9]|2[0-3]):[0-5][0-9]$ && $TIME2 =~ ^([01][0-9]|2[0-3]):[0-5][0-9]$ ]] || die "Trackingzeiten müssen HH:MM entsprechen."
  [[ -n $DHL_KEY ]] || TRACKING=false
}
prepare_files() {
  local deployment_source=${1:-$SOURCE_DIR}
  install -d -m 0750 "$APP_DIR" "$DATA_DIR"/{archive/{in,out},media,backups,postgres,redis,tmp,static}
  local saved_env=""; [[ -f $APP_DIR/.env ]] && saved_env=$(mktemp) && cp "$APP_DIR/.env" "$saved_env"
  rsync -a --delete --exclude=.git --exclude=.env --exclude='*.pyc' --exclude=__pycache__ --exclude=.pytest_cache "$deployment_source/" "$APP_DIR/"
  [[ -n $saved_env ]] && { cp "$saved_env" "$APP_DIR/.env"; rm -f "$saved_env"; }
  if [[ ! -f $APP_DIR/.env ]]; then
    local secret dbpass encryption hosts; secret=$(openssl rand -base64 48 | tr -d '\n'); dbpass=$(openssl rand -hex 32); encryption=$(openssl rand -base64 32 | tr -d '\n'); hosts="localhost,127.0.0.1,$(hostname -I | tr ' ' ',')"
    umask 077
    cat >"$APP_DIR/.env" <<EOF
BRIEFMONITOR_PORT=$PORT
INSTALLATION_NAME=$NAME
DJANGO_SECRET_KEY=$secret
DJANGO_ALLOWED_HOSTS=$hosts
COOKIE_SECURE=false
POSTGRES_DB=briefmonitor
POSTGRES_USER=briefmonitor
POSTGRES_PASSWORD=$dbpass
POSTGRES_HOST=postgres
CELERY_BROKER_URL=redis://redis:6379/0
CELERY_RESULT_BACKEND=redis://redis:6379/1
DJANGO_ADMIN_USERNAME=$ADMIN_USER
DJANGO_ADMIN_EMAIL=$ADMIN_EMAIL
DJANGO_ADMIN_PASSWORD=$ADMIN_PASSWORD
DHL_TRACKING_ENABLED=$TRACKING
DHL_API_KEY=$DHL_KEY
TRACKING_TIME_1=$TIME1
TRACKING_TIME_2=$TIME2
DATA_ENCRYPTION_KEY=$encryption
BRIEFMONITOR_GITHUB_REPOSITORY=$(github_repository_for_install)
BRIEFMONITOR_GITHUB_REF=${BRIEFMONITOR_GITHUB_REF:-main}
EOF
  fi
  chown -R root:root "$APP_DIR"; chmod 700 "$APP_DIR/briefmonitor.sh"; chmod 600 "$APP_DIR/.env"
  cp "$APP_DIR/systemd/quotas-briefmonitor.service" "$UNIT"; systemctl daemon-reload; systemctl enable quotas-briefmonitor.service
}
wait_health() {
  local i port; port=$(sed -n 's/^BRIEFMONITOR_PORT=//p' "$APP_DIR/.env")
  for i in {1..60}; do curl -fsS "http://127.0.0.1:$port/healthz" >/dev/null 2>&1 && return; sleep 5; done
  compose ps | tee -a "$LOG_FILE"; compose logs --tail=30 web worker beat | sed -E 's/(PASSWORD|API_KEY|SECRET_KEY)=[^ ]+/\1=[ENTFERNT]/g' | tee -a "$LOG_FILE"; die "Healthcheck nach fünf Minuten fehlgeschlagen."
}
run_selftest() { compose exec -T worker bash -c "tesseract --list-langs | grep -qx deu && pdftoppm -v >/dev/null 2>&1 && python -c 'import cv2,zxingcpp; from datetime import date; assert date(2026,7,29).month==7'"; }
install_app() { require_root; check_system; install_packages; check_nfs; read_config; prepare_files; (( $(df -Pk "$DATA_DIR" | awk 'NR==2{print $4}') >= 20971520 )) || die "Mindestens 20 GB freier Platz im Datenverzeichnis erforderlich."; compose build; compose up -d; compose exec -T web python manage.py migrate --noinput --run-syncdb; compose exec -T web python manage.py collectstatic --noinput; compose exec -T web python manage.py ensure_admin; systemctl restart quotas-briefmonitor.service; wait_health; run_selftest; summary; }
backup() {
  require_root; [[ -f $APP_DIR/.env ]] || die "Anwendung ist nicht installiert."; local stamp tmp final; stamp=$(date '+%Y-%m-%d_%H-%M-%S'); tmp=$(mktemp -d "$DATA_DIR/tmp/backup.XXXXXX"); final="$DATA_DIR/backups/quotas-briefmonitor-$stamp.tar.gz"
  compose exec -T postgres pg_dump -U briefmonitor briefmonitor >"$tmp/database.sql"; cp "$APP_DIR/.env" "$tmp/env"; chmod 600 "$tmp/env"; rsync -a "$DATA_DIR/archive" "$DATA_DIR/media" "$tmp/"; cp "$APP_DIR/docker-compose.yml" "$tmp/"; git -C "$APP_DIR" rev-parse HEAD >"$tmp/version.txt" 2>/dev/null || printf 'lokale Installation\n' >"$tmp/version.txt"
  tar -C "$tmp" -czf "$final.tmp" .; mv "$final.tmp" "$final"; sha256sum "$final" >"$final.sha256"; rm -rf "$tmp"; "$APP_DIR/scripts/backup-retention.sh"; log "Backup erstellt: $final";
}
restore() {
  require_root; local file=${1:-}; [[ -f $file && -f $file.sha256 ]] || die "Backup oder Prüfsumme fehlt."; (cd "$(dirname "$file")" && sha256sum -c "$(basename "$file").sha256") || die "Prüfsumme ungültig."; backup
  if [[ ${2:-} == --non-interactive ]]; then [[ ${BRIEFMONITOR_CONFIRM_RESTORE:-} == yes ]] || die "BRIEFMONITOR_CONFIRM_RESTORE=yes fehlt."; else read -r -p 'Restore wirklich ausführen? [ja/NEIN] ' answer; [[ $answer == ja ]] || die "Restore abgebrochen."; fi
  local tmp; tmp=$(mktemp -d "$DATA_DIR/tmp/restore.XXXXXX"); tar -xzf "$file" -C "$tmp"; compose stop web worker beat; rsync -a "$tmp/archive/" "$DATA_DIR/archive/"; rsync -a "$tmp/media/" "$DATA_DIR/media/"; compose up -d postgres redis; compose exec -T postgres psql -U briefmonitor -d postgres -c 'DROP DATABASE IF EXISTS briefmonitor;' -c 'CREATE DATABASE briefmonitor OWNER briefmonitor;'; compose exec -T postgres psql -U briefmonitor briefmonitor <"$tmp/database.sql"; rm -rf "$tmp"; compose up -d; compose exec -T web python manage.py migrate --noinput; wait_health; log "Restore abgeschlossen.";
}
doctor() { require_root; local failed=0; for cmd in 'docker version' 'docker compose version' 'systemctl is-active docker' 'timedatectl show -p Timezone --value | grep -qx Europe/Berlin' "test -w $DATA_DIR"; do bash -c "$cmd" >/dev/null 2>&1 && log "OK: $cmd" || { log "FEHLER: $cmd"; failed=1; }; done; check_nfs || failed=1; compose ps; run_selftest || failed=1; curl -fsS "http://127.0.0.1:$(sed -n 's/^BRIEFMONITOR_PORT=//p' "$APP_DIR/.env")/healthz" | jq . || failed=1; [[ $(df -Pk "$DATA_DIR" | awk 'NR==2{print $4}') -ge 1048576 ]] || { log "WARNUNG: Weniger als 1 GB frei."; failed=1; }; grep -q '^DHL_TRACKING_ENABLED=true' "$APP_DIR/.env" && log "DHL-Tracking konfiguriert (Schlüssel wird nicht angezeigt)." || log "DHL-Tracking deaktiviert."; return "$failed"; }
update_app() {
  require_root
  check_nfs
  [[ -f $APP_DIR/.env ]] || die "Die Anwendung ist nicht installiert."
  local requested_ref=${1:-} repository configured_ref update_ref tmp backup_file
  repository=${BRIEFMONITOR_GITHUB_REPOSITORY:-$(env_value BRIEFMONITOR_GITHUB_REPOSITORY || true)}
  configured_ref=$(env_value BRIEFMONITOR_GITHUB_REF || true)
  update_ref=${requested_ref:-${BRIEFMONITOR_GITHUB_REF:-${configured_ref:-main}}}
  [[ $repository =~ ^https://github\.com/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+(\.git)?$ ]] || die "Kein gültiges öffentliches GitHub-Repository konfiguriert. Setzen Sie BRIEFMONITOR_GITHUB_REPOSITORY in $APP_DIR/.env."
  [[ $update_ref =~ ^[A-Za-z0-9._/-]+$ && $update_ref != *..* ]] || die "Ungültiger Git-Ref für das Update."
  command -v git >/dev/null || die "Git ist nicht installiert."
  getent hosts github.com >/dev/null || die "GitHub ist per DNS nicht erreichbar."

  tmp=$(mktemp -d "$DATA_DIR/tmp/github-update.XXXXXX")
  log "Lade die Anwendung aus dem konfigurierten GitHub-Repository (Ref: $update_ref)."
  if ! git -c advice.detachedHead=false clone --quiet --depth 1 --branch "$update_ref" --single-branch -- "$repository" "$tmp/source"; then
    rm -rf "$tmp"
    die "Das Update konnte nicht von GitHub geladen werden. Die installierte Version bleibt unverändert."
  fi
  [[ -x $tmp/source/briefmonitor.sh && -f $tmp/source/docker-compose.yml && -f $tmp/source/Dockerfile ]] || { rm -rf "$tmp"; die "Das geladene Repository enthält kein vollständiges Briefmonitor-Paket."; }

  backup
  backup_file=$(find "$DATA_DIR/backups" -name '*.tar.gz' -printf '%T@ %p\n' | sort -nr | head -1 | cut -d' ' -f2-)
  prepare_files "$tmp/source"
  rm -rf "$tmp"
  compose build --pull
  compose up -d --remove-orphans
  compose exec -T web python manage.py migrate --noinput
  compose exec -T web python manage.py collectstatic --noinput
  systemctl restart quotas-briefmonitor.service
  wait_health || die "Update fehlgeschlagen. Sicherheitsbackup: $backup_file"
  log "GitHub-Update auf Ref $update_ref erfolgreich abgeschlossen."
}
uninstall_app() { require_root; local purge=${1:-}; [[ -d $APP_DIR ]] && compose down || true; systemctl disable --now quotas-briefmonitor.service 2>/dev/null || true; rm -f "$UNIT"; systemctl daemon-reload; if [[ $purge == --purge ]]; then printf 'WARNUNG: Alle lokalen Daten werden gelöscht; NFS bleibt unberührt.\n'; read -r -p 'Exakten Text eingeben: ' answer; [[ $answer == 'ALLE DATEN LOESCHEN' ]] || die "Abgebrochen."; backup; read -r -p 'Nochmals mit JA bestätigen: ' answer; [[ $answer == JA ]] || die "Abgebrochen."; rm -rf --one-file-system "$DATA_DIR"; else install -d -m 0700 "$DATA_DIR/config"; [[ -f $APP_DIR/.env ]] && cp "$APP_DIR/.env" "$DATA_DIR/config/.env"; fi; rm -rf --one-file-system "$APP_DIR"; log "Deinstallation abgeschlossen."; }
summary() { local port ip; port=$(sed -n 's/^BRIEFMONITOR_PORT=//p' "$APP_DIR/.env"); printf '\nQuotas-Briefmonitor wurde erfolgreich installiert.\n\nWeboberfläche:\n'; while read -r ip; do printf 'http://%s:%s\n' "$ip" "$port"; done < <(hostname -I | tr ' ' '\n' | grep -E '^[0-9]+\.' || true); printf '\nAdministrator: %s\nEingang: /mnt/nas/scan-in\nAusgang: /mnt/nas/scan-out\nDaten: %s\n\nStatus: sudo %s/briefmonitor.sh status\nLogs: sudo %s/briefmonitor.sh logs\nDiagnose: sudo %s/briefmonitor.sh doctor\nBackup: sudo %s/briefmonitor.sh backup\n\nDiese Anwendung ist für das lokale Heimnetz konfiguriert.\nRichten Sie ohne zusätzliche Absicherung keine Portweiterleitung aus dem Internet auf diesen Dienst ein.\n' "$ADMIN_USER" "$DATA_DIR" "$APP_DIR" "$APP_DIR" "$APP_DIR" "$APP_DIR"; }

cmd=${1:-}; shift || true
case "$cmd" in
  install) [[ ${1:-} == --non-interactive ]] && NON_INTERACTIVE=true; install_app;;
  update) update_app "${1:-}";; start|stop|restart) require_root; compose "$cmd";; status) require_root; compose ps;;
  logs) require_root; compose logs --tail=200 -f web worker beat reverse-proxy;; backup) backup;;
  restore) restore "${1:-}" "${2:-}";; doctor) doctor;; uninstall) uninstall_app "${1:-}";;
  "") usage;; *) usage; exit 2;;
esac
