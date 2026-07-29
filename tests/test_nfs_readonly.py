from pathlib import Path


def test_worker_nfs_mounts_are_read_only():
    compose = Path("docker-compose.yml").read_text()
    assert "/mnt/nas/scan-in:/data/scan-in:ro" in compose
    assert "/mnt/nas/scan-out:/data/scan-out:ro" in compose
    assert "/mnt/nas/scan-in:/data/scan-in:rw" not in compose
    assert "/mnt/nas/scan-out:/data/scan-out:rw" not in compose
