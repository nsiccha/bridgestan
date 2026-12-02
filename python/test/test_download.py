import io
import shutil
import tarfile
import urllib.error
from pathlib import Path

import pytest

import bridgestan as bs


@pytest.fixture
def source_download(tmp_path, monkeypatch):
    home = tmp_path / "homes"
    current = home / bs.download.CURRENT_BRIDGESTAN.name
    for module in (bs.download, bs.compile):
        monkeypatch.setattr(module, "HOME_BRIDGESTAN", home)
        monkeypatch.setattr(module, "CURRENT_BRIDGESTAN", current)
    monkeypatch.setenv("BRIDGESTAN", "")
    monkeypatch.setattr(bs.download, "sleep", lambda seconds: None)
    archives = {}
    pins = [(".", bs.download.DOGFOOD_SOURCE)] + list(
        bs.download.DOGFOOD_SOURCE["submodules"].items()
    )
    for path, pin in pins:
        archive = tmp_path / f"{pin['commit']}.tar.gz"
        name = "Makefile" if path == "." else "source.txt"
        data = pin["commit"].encode()
        with tarfile.open(archive, "w:gz") as tar:
            info = tarfile.TarInfo(f"repository-{pin['commit']}/{name}")
            info.size = len(data)
            tar.addfile(info, io.BytesIO(data))
        archives[f"{pin['repo']}/archive/{pin['commit']}.tar.gz"] = archive
    requests = []

    def retrieve(url, filename):
        requests.append(url)
        shutil.copyfile(archives[url], filename)
        return str(filename), None

    monkeypatch.setattr(bs.download.urllib.request, "urlretrieve", retrieve)
    return home, current, archives, requests


def test_download_bridgestan(source_download):
    home, current, archives, requests = source_download
    assert bs.compile.get_bridgestan_path(download=False) == ""
    assert Path(bs.compile.get_bridgestan_path()) == current
    assert (current / "Makefile").read_text() == bs.download.DOGFOOD_SOURCE["commit"]
    for path, pin in bs.download.DOGFOOD_SOURCE["submodules"].items():
        assert (current / path / "source.txt").read_text() == pin["commit"]
    assert len(requests) == 3
    assert Path(bs.compile.get_bridgestan_path(download=False)) == current
    assert len(requests) == 3
    assert list(home.iterdir()) == [current]


def test_partial_download_never_publishes(source_download, monkeypatch):
    home, current, archives, requests = source_download
    original = bs.download.urllib.request.urlretrieve
    math = bs.download.DOGFOOD_SOURCE["submodules"]["math"]

    def interrupted(url, filename):
        if math["commit"] in url:
            raise urllib.error.URLError("interrupted")
        return original(url, filename)

    monkeypatch.setattr(bs.download.urllib.request, "urlretrieve", interrupted)
    with pytest.raises(ValueError, match="Failed to download"):
        bs.download.get_bridgestan_src()
    assert not current.exists()
    assert list(home.iterdir()) == []


def test_archive_traversal_is_rejected(source_download, tmp_path):
    home, current, archives, requests = source_download
    archive = next(iter(archives.values()))
    with tarfile.open(archive, "w:gz") as tar:
        info = tarfile.TarInfo("../../escaped.txt")
        info.size = 3
        tar.addfile(info, io.BytesIO(b"bad"))
    with pytest.raises(ValueError, match="Failed to unpack"):
        bs.download.get_bridgestan_src()
    assert not (tmp_path / "escaped.txt").exists()
    assert not current.exists()
    assert list(home.iterdir()) == []


def test_existing_complete_install_survives(source_download):
    home, current, archives, requests = source_download
    bs.download.get_bridgestan_src()
    sentinel = current / "keep.txt"
    sentinel.write_text("existing")
    bs.download.get_bridgestan_src()
    assert sentinel.read_text() == "existing"
    assert list(home.iterdir()) == [current]
