import json
import tarfile
import tempfile
import urllib.error
import urllib.request
from pathlib import Path
from time import sleep

from .__version import __version__

DOGFOOD_SOURCE = json.loads(
    Path(__file__).with_name("dogfood_source.json").read_text(encoding="utf-8")
)
HOME_BRIDGESTAN = Path("~").expanduser() / ".bridgestan"
CURRENT_BRIDGESTAN = HOME_BRIDGESTAN / (
    f"bridgestan-{__version__}-dogfood-{DOGFOOD_SOURCE['commit'][:12]}"
)

RETRIES = 5


def _download_archive(repo: str, commit: str, dest: Path, staging: Path) -> None:
    url = f"{repo}/archive/{commit}.tar.gz"
    archive = staging / f"{commit}.tar.gz"
    for attempt in range(1, RETRIES + 1):
        try:
            urllib.request.urlretrieve(url, archive)
            break
        except urllib.error.HTTPError as error:
            raise ValueError(f"Failed to download {url}") from error
        except urllib.error.URLError as error:
            if attempt == RETRIES:
                raise ValueError(f"Failed to download {url}") from error
            print(f"Failed to download {url}. Retrying ({attempt + 1}/{RETRIES})...")
            sleep(1)
    unpacked = staging / commit
    try:
        with tarfile.open(archive) as tar:
            tar.extractall(unpacked, filter="data")
        roots = list(unpacked.iterdir())
        if len(roots) != 1 or not roots[0].is_dir():
            raise ValueError("Expected a single archive root directory")
        if dest.exists():
            dest.rmdir()  # A gitlink in the parent archive is an empty directory.
        roots[0].rename(dest)
    except Exception as error:
        raise ValueError(f"Failed to unpack {url} during installation") from error
    finally:
        archive.unlink(missing_ok=True)


def get_bridgestan_src() -> None:
    """Install the pinned dogfood source and its Stan/Math submodules atomically."""
    HOME_BRIDGESTAN.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix=".download-", dir=HOME_BRIDGESTAN) as temp:
        staging = Path(temp)
        src = staging / "bridgestan"
        _download_archive(
            DOGFOOD_SOURCE["repo"], DOGFOOD_SOURCE["commit"], src, staging
        )
        for path, sub in DOGFOOD_SOURCE["submodules"].items():
            _download_archive(sub["repo"], sub["commit"], src / path, staging)
        try:
            src.rename(CURRENT_BRIDGESTAN)
        except OSError:
            # Another process may have installed the same complete source first.
            if not (CURRENT_BRIDGESTAN / "Makefile").is_file():
                raise
