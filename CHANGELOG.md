# Changelog

## 2.9.1

- Add `bs_output_metadata()` and `bs_free_output_metadata()` in C and
  `StanModel.output_metadata()` in Python. The `bridgestan-output-metadata/1`
  JSON contract exposes every constrained output's recursive sized type from
  the bound native model, preserving zero axes and tuple structure without
  numerical evaluation. Python reports missing library support and unsupported
  envelopes explicitly.
- Keep language package versions synchronized with the native API version.

## 2.9.0

Upstream BridgeStan 2.9.0 and the existing dogfood source, memory-release,
domain-error, and wrapper safety repairs.
