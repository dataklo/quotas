from pathlib import Path

SCRIPT = Path(__file__).parents[1] / "briefmonitor.sh"

def test_management_commands_are_implemented():
    text = SCRIPT.read_text()
    assert "set -Eeuo pipefail" in text
    for command in ("install", "update", "start", "stop", "restart", "status", "logs", "backup", "restore", "doctor", "uninstall"):
        assert command in text
    assert "/mnt/nas/scan-in" in text and "/mnt/nas/scan-out" in text

def test_secrets_are_not_logged():
    text = SCRIPT.read_text()
    assert "log \"$ADMIN_PASSWORD\"" not in text
    assert "log \"$DHL_KEY\"" not in text


def test_update_downloads_and_validates_github_package_before_backup():
    text = SCRIPT.read_text()
    update = text[text.index("update_app()") : text.index("uninstall_app()")]
    assert "https://github" in update
    assert 'clone --quiet --depth 1 --branch "$update_ref"' in update
    assert "briefmonitor.sh" in update
    assert update.index("git -c advice.detachedHead=false clone") < update.index("backup\n")
    assert 'prepare_files "$tmp/source"' in update
    assert "compose build --pull" in update
