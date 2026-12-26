# Changelog

## 2.9.4

- Rust: `download_bridgestan_src()` installs the source commits this fork pins,
  as the Julia, Python and R packages do, in the directory they share. Since
  2.9.1 it had asked upstream for a release that does not exist and failed.
- Julia: clarify how to enable threading for `release_memory` and how much
  memory glibc can retain. Report missing model functions consistently in
  `release_memory` and `output_metadata`.

## 2.9.3

- Keep the Julia model alive throughout `output_metadata(sm)`. Validate the
  complete JSON envelope with JSON.jl and return the original string, including
  its whitespace and key order. Truncated and ambiguous results now raise errors.
- Reject duplicate keys in native output metadata before reporting shapes to
  callers. Rebuild model libraries to pick up this check. The C API is unchanged.

## 2.9.2

- Add `output_metadata(sm)` to BridgeStan.jl, the Julia counterpart of
  Python's `StanModel.output_metadata()`. It returns the
  `bridgestan-output-metadata/1` JSON text of a bound model as a `String`,
  frees the native allocation, throws BridgeStan's error message on failure,
  and names the missing C function when the model library predates the
  capability. The other language packages and the native version move to
  2.9.2 with it; the C API is unchanged.

## 2.9.1

- Add `bs_output_metadata()` and `bs_free_output_metadata()` in C and
  `StanModel.output_metadata()` in Python. The `bridgestan-output-metadata/1`
  JSON contract exposes every constrained output's recursive sized type from
  the bound native model, preserving zero axes and tuple structure without
  numerical evaluation. Python reports missing library support and unsupported
  envelopes explicitly.
- The `stan` submodule follows `nsiccha/stan` (`dogfood`): Stan 2.40.0 plus
  virtual `get_constrained_sizedtypes()` and `get_unconstrained_sizedtypes()`
  on `stan::model::model_base` (reported as Stan 2.40.1). Upstream Stan lacks
  them (stan-dev/stan#3175), and `src/bridgestan.cpp` no longer compiles
  against it. Rebuild model libraries; the Julia, Python and R source pins
  download the matching sources.
- Keep language package versions synchronized with the native API version.

## 2.9.0

Upstream BridgeStan 2.9.0 and the existing dogfood source, memory-release,
domain-error, and wrapper safety repairs.
