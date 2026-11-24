#!/usr/bin/env bash
# Generate synthetic audio fixtures for Gramotune (docs/08-testing-spec.md §2).
#
# All audio is synthesized (sine sweeps, noise bursts, impulse trains with
# known sample indices) so there are no copyright issues. Output is committed
# under test_assets/ together with test_assets/manifest.json.
#
# Needs ffmpeg on the dev machine (the only encoder available here; flac,
# lame and opusenc are not installed, so ffmpeg's native libmp3lame,
# libvorbis, libopus and flac encoders are used).
#
# Usage: tool/gen_fixtures.sh [--clean]
set -euo pipefail
cd "$(dirname "$0")/.."

exec python3 tool/gen_fixtures.py "$@"
