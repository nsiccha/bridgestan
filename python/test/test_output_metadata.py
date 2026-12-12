"""Native producer acceptance. Build test_models/output_metadata first."""

import ctypes
import json
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from unittest.mock import Mock

import pytest

from bridgestan import (
    OUTPUT_METADATA_FORMAT,
    OutputMetadataError,
    OutputMetadataSchemaError,
    OutputMetadataUnavailableError,
    StanModel,
)
from bridgestan.metadata import decode_output_metadata

LIBRARY = (
    Path(__file__).resolve().parents[2]
    / "test_models/output_metadata/output_metadata_model.so"
)


def bound(n=2, length=2, labels=(1, 1, 2), seed=1234):
    return StanModel(
        LIBRARY,
        data={"N": n, "L": length, "labels": list(labels)},
        seed=seed,
        warn=False,
    )


def outputs(model):
    metadata = model.output_metadata()
    assert metadata["format"] == OUTPUT_METADATA_FORMAT
    return {output["name"]: output for output in metadata["outputs"]}


def test_native_request_bound_shapes():
    first = bound()
    second = bound(n=3, length=0, labels=(1, 2, 3))
    # Both instances are alive while queries run on different threads.
    with ThreadPoolExecutor(max_workers=2) as executor:
        a, b = list(executor.map(outputs, (first, second)))
    for row, n, j, length in ((a, 2, 2, 2), (b, 3, 3, 0)):
        assert row["direct"]["type"] == {"name": "matrix", "rows": n, "cols": 0}
        assert row["zero_outer"]["type"] == {"name": "matrix", "rows": 0, "cols": n}
        assert row["derived"]["type"] == {"name": "matrix", "rows": j, "cols": 0}
        assert row["derived"]["block"] == "transformed_parameters"
        assert row["alpha"]["type"] == {"name": "real"}
        assert row["ordinary"]["type"] == {"name": "matrix", "rows": 2, "cols": 3}
        assert row["square"]["type"] == {"name": "matrix", "rows": 3, "cols": 3}
        assert row["squares"]["type"] == {
            "name": "array",
            "length": 2,
            "element_type": {"name": "matrix", "rows": 2, "cols": 2},
        }
        assert row["empty_array"]["type"] == {
            "name": "array",
            "length": 0,
            "element_type": {
                "name": "array",
                "length": n,
                "element_type": {"name": "matrix", "rows": 2, "cols": 3},
            },
        }
        assert row["nested"]["type"] == {
            "name": "tuple",
            "num_elements": 2,
            "element_types": [
                {"name": "matrix", "rows": j, "cols": 0},
                {
                    "name": "tuple",
                    "num_elements": 2,
                    "element_types": [
                        {"name": "vector", "length": 2},
                        {"name": "real"},
                    ],
                },
            ],
        }
        assert row["tuples"]["type"] == {
            "name": "array",
            "length": length,
            "element_type": {
                "name": "tuple",
                "num_elements": 2,
                "element_types": [
                    {"name": "matrix", "rows": n, "cols": 0},
                    {"name": "real"},
                ],
            },
        }
        assert row["count"]["type"] == {"name": "int"}
        assert row["count"]["block"] == "generated_quantities"
        assert row["z"]["type"] == {"name": "complex"}
        assert row["zv"]["type"] == {"name": "complex_vector", "length": 2}
        assert row["zm"]["type"] == {"name": "complex_matrix", "rows": 2, "cols": 0}
    # No numerical method is called: each such block unconditionally rejects.
    assert list(a) == [
        "alpha",
        "direct",
        "zero_outer",
        "ordinary",
        "square",
        "squares",
        "empty_array",
        "nested",
        "tuples",
        "z",
        "zv",
        "zm",
        "derived",
        "seeded",
        "count",
    ]
    assert outputs(first) == a
    assert outputs(second) == b
    a["direct"]["type"]["rows"] = 999
    assert outputs(first)["direct"]["type"]["rows"] == 2


def test_metadata_uses_constructor_seed():
    rows = [outputs(bound(seed=seed))["seeded"]["type"]["rows"] for seed in range(8)]
    assert len(set(rows)) > 1
    assert outputs(bound(seed=3))["seeded"]["type"]["rows"] == rows[3]


def test_c_ownership_and_errors():
    model = bound()
    model.output_metadata()  # Configure the actual exported C signatures.
    lib = model.stanlib
    pointer = ctypes.c_void_p()
    error = ctypes.c_char_p()
    assert (
        lib.bs_output_metadata(model.model, ctypes.byref(pointer), ctypes.byref(error))
        == 0
    )
    assert not error.value
    retained = ctypes.string_at(pointer)
    second = ctypes.c_void_p()
    assert lib.bs_output_metadata(model.model, ctypes.byref(second), None) == 0
    assert pointer.value != second.value
    lib.bs_free_output_metadata(second)
    model.__del__()
    assert ctypes.string_at(pointer) == retained
    assert json.loads(retained)["format"] == OUTPUT_METADATA_FORMAT
    lib.bs_free_output_metadata(pointer)
    lib.bs_free_output_metadata(None)
    pointer = ctypes.c_void_p(1)  # Failure clears the caller's output slot.
    assert (
        lib.bs_output_metadata(None, ctypes.byref(pointer), ctypes.byref(error)) == -1
    )
    assert not pointer.value
    assert b"must not be null" in error.value
    lib.bs_free_error_msg(error)
    assert lib.bs_output_metadata(None, None, None) == -1


def fake_model(library):
    model = object.__new__(StanModel)
    model.model = 1
    model.stanlib = library
    model._destruct = Mock()
    model._free_error = Mock()
    return model


@pytest.mark.parametrize(
    "symbols", [[], ["bs_output_metadata"], ["bs_free_output_metadata"]]
)
def test_missing_capability_is_explicit(symbols):
    with pytest.raises(OutputMetadataUnavailableError, match="recompile"):
        fake_model(Mock(spec=symbols)).output_metadata()


@pytest.mark.parametrize(
    "data",
    [
        b"\xff",
        b"not json",
        b"[]",
        b"{}",
        b'{"format":"bridgestan-output-metadata/1","outputs":[',
        b'{"format":"bridgestan-output-metadata/1","outputs":[]}{}',
        b'{"format":"bridgestan-output-metadata/2","outputs":[]}',
        b'{"format":"bridgestan-output-metadata/1","outputs":{}}',
    ],
)
def test_decode_rejects_bad_envelopes(data):
    with pytest.raises(OutputMetadataSchemaError):
        decode_output_metadata(data)


def test_decode_accepts_reordered_envelope():
    data = b' { "outputs" : [], "format" : "bridgestan-output-metadata/1" }\n'
    assert decode_output_metadata(data) == {
        "outputs": [],
        "format": OUTPUT_METADATA_FORMAT,
    }


def test_native_rejection_releases_only_error():
    message = ctypes.create_string_buffer(b"duplicate object key")
    lib = Mock()

    def reject(model, result, error):
        ctypes.cast(result, ctypes.POINTER(ctypes.c_void_p))[0] = None
        ctypes.cast(error, ctypes.POINTER(ctypes.c_char_p))[0] = ctypes.cast(
            message, ctypes.c_char_p
        )
        return -1

    lib.bs_output_metadata.side_effect = reject
    model = fake_model(lib)
    with pytest.raises(OutputMetadataError, match="duplicate object key"):
        model.output_metadata()
    model._free_error.assert_called_once()
    lib.bs_free_output_metadata.assert_not_called()


@pytest.mark.parametrize(
    "data, status", [(b"not json", 0), (b"\xff", 0), (b"{}", 0), (b"{}", -1)]
)
def test_native_result_freed_on_failure(data, status):
    buffer = ctypes.create_string_buffer(data)
    error_buffer = ctypes.create_string_buffer(b"unsupported metadata type")
    lib = Mock()

    def query(model, result, error):
        ctypes.cast(result, ctypes.POINTER(ctypes.c_void_p))[0] = ctypes.addressof(
            buffer
        )
        if status:
            ctypes.cast(error, ctypes.POINTER(ctypes.c_char_p))[0] = ctypes.cast(
                error_buffer, ctypes.c_char_p
            )
        return status

    lib.bs_output_metadata.side_effect = query
    model = fake_model(lib)
    with pytest.raises(OutputMetadataError):
        model.output_metadata()
    lib.bs_free_output_metadata.assert_called_once()
    assert lib.bs_free_output_metadata.call_args.args[0].value == ctypes.addressof(
        buffer
    )
    assert model._free_error.call_count == bool(status)
