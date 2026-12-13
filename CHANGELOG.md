# Changelog

All notable changes to `festival-tap/user-stories` will be documented in this file.

## [v1.1.0] - 2026-12-13

### Added
- **US-09 Spec:** `specs/us-09-spending-calculation.txt` defining mathematical invariants for volume and price calculations.
- **US-09 Test:** `acceptance-back/test-us-09-calculation-verification.sh` using zero-latency time simulation to verify `volume_dispensed`, `total_spent`, and `total_price`.

### Impact
- Downstream `cloud-deploy` CI will fail (Red Phase) until `api-contract`, `ports`, and `core` are updated to support the new calculation fields.