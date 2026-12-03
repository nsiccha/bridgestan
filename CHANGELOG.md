# Changelog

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
