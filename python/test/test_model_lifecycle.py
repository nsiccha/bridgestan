"""Exercise native ownership failures without compiling a Stan model."""

import ctypes
import gc
import warnings
from unittest.mock import Mock

import pytest

from bridgestan.__version import __version_info__
from bridgestan.model import StanModel, StanRNG, c_print_callback


@pytest.fixture
def native_library(monkeypatch, tmp_path):
    lib = Mock()
    lib.bs_model_construct.return_value = 123
    lib.bs_rng_construct.return_value = 456
    lib.bs_param_unc_num.return_value = 4
    lib.bs_param_num.return_value = 5
    lib.bs_set_print_callback.return_value = 0
    path = tmp_path / "model.so"
    path.touch()
    monkeypatch.setattr("bridgestan.model.ctypes.CDLL", lambda _: lib)
    monkeypatch.setattr("bridgestan.model.windows_dll_path_setup", lambda: None)
    monkeypatch.setattr(StanModel, "model_version", lambda _: __version_info__)
    return lib, path


def test_model_cleanup_after_version_warning(native_library, monkeypatch):
    lib, path = native_library
    monkeypatch.setattr(StanModel, "model_version", lambda _: (0, 0, 0))
    with warnings.catch_warnings():
        warnings.simplefilter("error", RuntimeWarning)
        with pytest.raises(RuntimeWarning, match="version of the compiled model"):
            StanModel(path, warn=False)
    gc.collect()
    lib.bs_model_destruct.assert_called_once_with(123)


def test_model_cleanup_after_missing_symbol(native_library):
    lib, path = native_library
    del lib.bs_name
    with pytest.raises(AttributeError, match="bs_name"):
        StanModel(path, warn=False)
    gc.collect()
    lib.bs_model_destruct.assert_called_once_with(123)


def test_null_model_is_not_destroyed(native_library):
    lib, path = native_library
    lib.bs_model_construct.return_value = None
    with pytest.raises(RuntimeError, match="Unknown error in bs_model_construct"):
        StanModel(path, warn=False)
    gc.collect()
    lib.bs_model_destruct.assert_not_called()


def test_callback_failure_prevents_construction(native_library):
    lib, path = native_library
    message = ctypes.create_string_buffer(b"callback setup failed")

    def fail_callback(callback, error):
        ctypes.cast(error, ctypes.POINTER(ctypes.c_char_p))[0] = ctypes.cast(
            message, ctypes.c_char_p
        )
        return -1

    lib.bs_set_print_callback.side_effect = fail_callback
    with pytest.raises(RuntimeError, match="callback setup failed"):
        StanModel(path, warn=False)
    lib.bs_model_construct.assert_not_called()
    lib.bs_model_destruct.assert_not_called()
    lib.bs_free_error_msg.assert_called_once()


def test_error_message_freed_on_decoding_failure(native_library):
    lib, path = native_library
    model = StanModel(path, warn=False)
    message = ctypes.c_char_p(b"\xff")
    with pytest.raises(UnicodeDecodeError):
        model._handle_error(message, "test")
    lib.bs_free_error_msg.assert_called_once_with(message)


def test_model_destructor_is_idempotent(native_library):
    lib, path = native_library
    model = StanModel(path, warn=False)
    model.__del__()
    model.__del__()
    del model
    gc.collect()
    lib.bs_model_destruct.assert_called_once_with(123)


def test_rng_destructor_is_idempotent(native_library):
    lib, _ = native_library
    rng = StanRNG(lib, 1234)
    rng.__del__()
    rng.__del__()
    del rng
    gc.collect()
    lib.bs_rng_destruct.assert_called_once_with(456)


def test_rng_requires_destructor_before_allocation(native_library):
    lib, _ = native_library
    del lib.bs_rng_destruct
    with pytest.raises(AttributeError, match="bs_rng_destruct"):
        StanRNG(lib, 1234)
    lib.bs_rng_construct.assert_not_called()


def test_print_callback_preserves_size_t():
    sizes = []

    @c_print_callback
    def record_size(data, size):
        sizes.append(size)

    # Do not dereference data; exercise the ABI with a size that signed int
    # cannot represent, on both 32-bit and 64-bit platforms.
    size = 1 << (ctypes.sizeof(ctypes.c_size_t) * 8 - 1)
    record_size(None, size)
    assert sizes == [size]
