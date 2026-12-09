"""Conservative change detection for tools sharing the same source JSON."""
from hashlib import sha256
from pathlib import Path


def read_revision(path: Path) -> str | None:
    try:
        return sha256(path.read_bytes()).hexdigest()
    except FileNotFoundError:
        return None


def take_revisions(root, names):
    root = Path(root)
    return {name: read_revision(root / name) for name in names}


def changed_files(root, known, names):
    actual = take_revisions(root, names)
    return [name for name, revision in actual.items() if known.get(name) != revision]
