"""The versioned, instance-bound constrained output metadata contract."""

import json
from typing import Any

OUTPUT_METADATA_FORMAT = "bridgestan-output-metadata/1"


class OutputMetadataError(RuntimeError):
    """The native model could not provide output metadata."""


class OutputMetadataUnavailableError(OutputMetadataError):
    """The loaded library lacks the output metadata API; recompile it."""


class OutputMetadataSchemaError(OutputMetadataError):
    """The loaded library returned malformed or unsupported metadata."""


def decode_output_metadata(data: bytes) -> dict[str, Any]:
    """Decode an envelope produced and type-checked by the native API."""
    try:
        value = json.loads(data.decode("utf-8"))
    except (UnicodeDecodeError, ValueError) as error:
        raise OutputMetadataSchemaError("Invalid output metadata JSON") from error
    if not isinstance(value, dict) or value.get("format") != OUTPUT_METADATA_FORMAT:
        raise OutputMetadataSchemaError("Unsupported output metadata format")
    if not isinstance(value.get("outputs"), list):
        raise OutputMetadataSchemaError("Output metadata must contain an outputs list")
    return value
