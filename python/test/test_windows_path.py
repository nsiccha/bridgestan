import os
import subprocess

import pytest

from bridgestan import compile

LAYOUTS = ("math/lib/tbb", "stan/lib/stan_math/lib/tbb")


@pytest.mark.parametrize("layout", LAYOUTS)
def test_source_layout(tmp_path, layout):
    tbb = tmp_path / layout
    tbb.mkdir(parents=True)
    (tbb / "tbb.dll").touch()
    assert compile.tbb_library_path(tmp_path) == os.fspath(tbb)


def test_fork_layout_precedes_unused_stan_submodule(tmp_path):
    for layout in LAYOUTS:
        tbb = tmp_path / layout
        tbb.mkdir(parents=True)
        (tbb / "tbb.dll").touch()
    assert compile.tbb_library_path(tmp_path) == os.fspath(tmp_path / LAYOUTS[0])


@pytest.mark.parametrize("layout", LAYOUTS)
def test_windows_fallback_preserves_source_override(tmp_path, monkeypatch, layout):
    tbb = tmp_path / layout
    tbb.mkdir(parents=True)
    (tbb / "tbb.dll").touch()
    (tmp_path / "Makefile").touch()
    monkeypatch.setenv("BRIDGESTAN", os.fspath(tmp_path))
    monkeypatch.setenv("PATH", "existing")
    monkeypatch.setattr(compile, "IS_WINDOWS", True)
    monkeypatch.setattr(compile, "WINDOWS_PATH_SET", False)
    added = []
    monkeypatch.setattr(os, "add_dll_directory", added.append, raising=False)

    def where(args, **kwargs):
        if args == ["where.exe", "tbb.dll"]:
            raise subprocess.CalledProcessError(1, args)
        return subprocess.CompletedProcess(args, 0, stdout=b"C:/mingw/libstdc++-6.dll")

    monkeypatch.setattr(subprocess, "run", where)
    compile.windows_dll_path_setup()
    assert added[0] == os.fspath(tbb)
    assert os.environ["PATH"] == os.fspath(tbb) + ";existing"
    assert os.environ["BRIDGESTAN"] == os.fspath(tmp_path)
    assert compile.WINDOWS_PATH_SET


def test_existing_custom_tbb_path_needs_no_source_lookup(monkeypatch):
    monkeypatch.setenv("PATH", "custom-tbb;mingw")
    monkeypatch.setattr(compile, "IS_WINDOWS", True)
    monkeypatch.setattr(compile, "WINDOWS_PATH_SET", False)
    added = []
    monkeypatch.setattr(os, "add_dll_directory", added.append, raising=False)
    monkeypatch.setattr(
        subprocess,
        "run",
        lambda *args, **kwargs: subprocess.CompletedProcess(
            args, 0, stdout=b"C:/custom-tbb/tbb.dll"
        ),
    )

    def no_source():
        pytest.fail("an existing DLL path must not download or select another source")

    monkeypatch.setattr(compile, "get_bridgestan_path", no_source)
    compile.windows_dll_path_setup()
    assert added[0] == "C:/custom-tbb"
    assert os.environ["PATH"] == "custom-tbb;mingw"


def test_missing_dll_does_not_add_an_empty_directory(tmp_path, monkeypatch):
    (tmp_path / LAYOUTS[0]).mkdir(parents=True)
    monkeypatch.setenv("BRIDGESTAN", os.fspath(tmp_path))
    monkeypatch.setenv("PATH", "existing")
    monkeypatch.setattr(compile, "IS_WINDOWS", True)
    monkeypatch.setattr(compile, "WINDOWS_PATH_SET", False)
    monkeypatch.setattr(os, "add_dll_directory", lambda path: None, raising=False)

    def missing(args, **kwargs):
        raise subprocess.CalledProcessError(1, args)

    monkeypatch.setattr(subprocess, "run", missing)
    with pytest.warns(RuntimeWarning) as warnings:
        compile.windows_dll_path_setup()
    assert any("TBB's DLL was not found" in str(w.message) for w in warnings)
    assert os.environ["PATH"] == "existing"
    assert not compile.WINDOWS_PATH_SET
