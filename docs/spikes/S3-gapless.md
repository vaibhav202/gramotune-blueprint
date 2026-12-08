# S3 — Gapless boundaries

Status: ✅ GO for the four promised formats
Box: 2 sessions · Spec: docs/03-engine-spec.md §5, docs/08-testing-spec.md §4 · Risk: R3 · P-02

## Method

- The S2 decoder (`MediaCodecDecoder`) decodes both halves of each
  continuous-sine pair from `test_assets/`.
- For every pair the runner dumps the extractor track format
  (`AMediaFormat_toString`), decodes both halves, and measures the join
  discontinuity `|B[0] − A[last]|` for every trailing trim of A (0–4096
  frames), reporting where the minimum falls.
- The trim planner prototype (`packages/engine/lib/src/timeline/trim_planner.dart`)
  turns the metadata into per-item trims, with host tests
  (`packages/engine/test/trim_planner_test.dart`, 10 cases).
- Device: Nothing Phone (4a), Android 17 (API 37), arm64.

## Findings per format

| Format | Delay/padding metadata from the extractor | Leading trim needed | Trailing padding measured |
|---|---|---|---|
| FLAC | none | no (lossless, no encoder delay) | 0 (22050 decoded = 0.5 s) |
| MP3 (LAME) | `encoder-delay` 576, `encoder-padding` 1566 | no, the platform trims it | 0 (22050 decoded) |
| AAC (M4A) | `encoder-delay` 1024, `encoder-padding` 0 | no, the platform trims it | 478 (22528 decoded for 22050 valid) |
| Opus | none | no, pre-skip handled by the platform | 648 (24648 decoded for 24000 valid) |

- **The platform trims the leading delay itself** on this device (confirms
  S2's offset-0 match): subtracting the metadata delay again would over-trim.
- `durationUs × rate` predicts the valid length exactly (500 ms → 22050 at
  44.1 kHz, 24000 at 48 kHz), so the trailing trim has a reliable source even
  when the padding key is absent or zero: `trailing = decoded − leading − valid`.
- The join error without a trailing trim is already below the sine's natural
  slope for all four formats (0.0002–0.0057 vs 0.031), so a pure sine cannot
  prove phase continuity: any trim at a multiple of the period aligns too.
  **The gapless suite needs a non-periodic fixture (chirp or noise) for this
  criterion.** This is a fixture limitation, not a decoder one.

## The planner

- `planTrim`: leading = metadata delay only when the platform does not trim
  it; trailing = `decoded − leading − valid`, with the container padding
  preferred when both ends are trimmed. Clamped, never negative.
- `TailHoldBack`: ring buffer that holds the last N frames and discards them
  at end of stream, so the engine can always drop the trailing padding even
  when it is discovered late. Preallocated; the sample data is never copied.

## Formats promised sample-accurate gapless in v1.0

FLAC, MP3 (LAME-tagged), AAC (M4A), Opus. Vorbis decodes correctly but has no
standard delay/padding metadata, so it stays best-effort (not promised).
Untagged MP3 needs a heuristic trim (the platform applies no delay then).

## Exit

Boundary error per format after the plan: 0 residual padding for FLAC/MP3,
478 frames trimmed for AAC, 648 for Opus; the planner's numbers come from
metadata plus duration, all verified on the host tests. **GO.**
