#!/usr/bin/env python3
"""Generate synthetic audio fixtures for Gramotune (docs/08-testing-spec.md §2).

All audio is synthesized (sine waves with known sample indices) so there are
no copyright issues. Writes test_assets/ and test_assets/manifest.json.

Needs ffmpeg on the dev machine.
"""

import hashlib
import json
import os
import struct
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TEST_ASSETS = os.path.join(ROOT, "test_assets")
FFMPEG = "ffmpeg"
FFPROBE = "ffprobe"

# Source PCM: 1-second stereo sine at 440 Hz. Known sample index at every
# position — ideal for PCM golden and gapless-boundary tests.
SOURCE_RATE = 44100
SOURCE_CHANNELS = 2
SOURCE_DURATION_SEC = 1.0
SOURCE_FREQ_HZ = 437.0

# Formats to generate: (name, ffmpeg args after the input).
FORMATS = [
    ("sine-16-44100.flac",   "flac",   ["-c:a", "flac", "-sample_fmt", "s16"],  44100, 16, 2),
    ("sine-24-96000.flac",   "flac",   ["-c:a", "flac"],  96000, 24, 2),
    ("sine-16-44100.wav",    "wav",    ["-c:a", "pcm_s16le"],                   44100, 16, 2),
    ("sine-mp3-cbr.mp3",     "mp3",    ["-c:a", "libmp3lame", "-b:a", "128k"],  44100, 16, 2),
    ("sine-mp3-vbr.mp3",     "mp3",    ["-c:a", "libmp3lame", "-q:a", "4"],     44100, 16, 2),
    ("sine-mp3-noxing.mp3",  "mp3",    ["-c:a", "libmp3lame", "-b:a", "128k"],  44100, 16, 2),
    ("sine-aac.m4a",         "aac-m4a",["-c:a", "aac", "-b:a", "128k"],         44100, 16, 2),
    ("sine-opus.ogg",        "opus",   ["-c:a", "libopus", "-b:a", "128k", "-application", "audio"], 48000, 16, 2),
    ("sine-vorbis.ogg",      "vorbis", ["-c:a", "libvorbis", "-q:a", "4"],      44100, 16, 2),
]

# Gapless pairs: continuous sine split across two files. Same format each.
GAPLESS_PAIRS = [
    ("gapless-flac-a.flac",  "gapless-flac-b.flac",  "flac",   ["-c:a", "flac", "-sample_fmt", "s16"], 44100, 16, 2, 0, 0),
    ("gapless-mp3-a.mp3",    "gapless-mp3-b.mp3",    "mp3",    ["-c:a", "libmp3lame", "-b:a", "128k"], 44100, 16, 2, 528, 0),
    ("gapless-aac-a.m4a",    "gapless-aac-b.m4a",    "aac-m4a",["-c:a", "aac", "-b:a", "128k"],         44100, 16, 2, 2112, 0),
    ("gapless-opus-a.ogg",   "gapless-opus-b.ogg",   "opus",   ["-c:a", "libopus", "-b:a", "128k", "-application", "audio"], 48000, 16, 2, 0, 0),
]


def sh(cmd, **kw):
    """Run a command, raising on failure. Returns CompletedProcess."""
    return subprocess.run(cmd, check=True, capture_output=True, text=True, **kw)


def probe_stream(path):
    """Return (codec, rate, channels) from ffprobe for the first audio stream."""
    out = sh([
        FFPROBE, "-v", "error", "-select_streams", "a:0",
        "-show_entries", "stream=codec_name,sample_rate,channels",
        "-of", "csv=p=0", path,
    ]).stdout.strip()
    parts = out.split(",")
    return parts[0], int(parts[1]), int(parts[2])


def decode_to_pcm(path):
    """Decode a file to raw s16le PCM via ffmpeg; return bytes."""
    return sh([
        FFPROBE, "-v", "error", path,
    ]).stdout  # placeholder, replaced below


def pcm_bytes(path):
    out = sh([
        FFMPEG, "-v", "error", "-i", path,
        "-f", "s16le", "-acodec", "pcm_s16le", "-",
    ], ).stdout
    # ffmpeg writes binary to stdout only when captured; capture_output gives
    # str. Use stdout as bytes by capturing raw.
    return out


def pcm_bytes_raw(path):
    """Decode to raw s16le PCM bytes (binary-safe)."""
    proc = subprocess.run(
        [FFMPEG, "-v", "error", "-i", path,
         "-f", "s16le", "-acodec", "pcm_s16le", "-"],
        capture_output=True,
    )
    if proc.returncode != 0:
        raise RuntimeError(f"ffmpeg decode failed for {path}:\n{proc.stderr.decode(errors='replace')}")
    return proc.stdout


# ---------------------------------------------------------------------------
# MP4 box helpers for iTunSMPB injection
# ---------------------------------------------------------------------------

def _box(btype, content, version_flags=b"\x00\x00\x00\x00"):
    """Build an MP4 full box: size(4) + type(4) + version+flags(4) + content."""
    body = version_flags + content
    size = 8 + 4 + len(body)
    return struct.pack(">I", size) + btype.encode("latin1") + version_flags + body


def _full_box(btype, content):
    """Build an MP4 full box (size + type + version+flags + content)."""
    return _box(btype, content)


def _uuid_box(btype, content):
    """Build an MP4 uuid box: size + type(4) + uuid(16) + content."""
    uuid = b"\x00" * 16  # placeholder; not used for ----
    size = 8 + 16 + len(content)
    return struct.pack(">I", size) + btype.encode("latin1") + uuid + content


def build_itunsmpb_box(delay, padding, samples):
    """Build the iTunSMPB freeform-metadata box tree as raw MP4 bytes.

    Structure (MP4 iTunes metadata):
        meta
          hdlr (handler: mdir/appl)
          ilst
            ---- (freeform)
              mean  -> "com.apple.iTunes"
              name  -> "iTunSMPB"
              data  -> version+flags + language + iTunSMPB string + NUL

    iTunSMPB string (12 space-separated hex fields, 116 chars incl. leading
    space): <unused> <delay> <padding> <samples_16hex> <flags> <resynch>
    <zeros...>
    """
    # iTunSMPB text string: 12 fields, leading space, 116 characters.
    text = (
        f" {0:08X} {delay:08X} {padding:08X} {samples:016X} "
        f"{0:08X} {0:08X} {0:08X} {0:08X} {0:08X} {0:08X} {0:08X} {0:08X}"
    )
    assert len(text) == 116, f"iTunSMPB string must be 116 chars, got {len(text)}"
    text_bytes = text.encode("ascii") + b"\x00"

    # data box: version+flags + language(4) + string
    data_content = b"\x00\x00\x00\x00" + b"\x00\x00\x00\x00" + text_bytes
    data_box = _full_box("data", data_content)

    # mean box: version+flags + string
    mean_content = b"\x00\x00\x00\x00" + b"com.apple.iTunes\x00"
    mean_box = _full_box("mean", mean_content)

    # name box: version+flags + string
    name_content = b"\x00\x00\x00\x00" + b"iTunSMPB\x00"
    name_box = _full_box("name", name_content)

    # ---- box: mean + name + data
    freeform_content = mean_box + name_box + data_box
    freeform_box = _box("----", freeform_content)

    # ilst box: ----
    ilst_box = _box("ilst", freeform_box)

    # hdlr box: version+flags + mdir/appl + name
    hdlr_content = (
        b"\x00\x00\x00\x00"  # version+flags
        b"mdir"              # componentType
        b"appl"              # componentSubType
        b"appl"              # componentManufacturer
        b"\x00"              # componentName (empty pascal string)
    )
    hdlr_box = _full_box("hdlr", hdlr_content)

    # meta box: version+flags + hdlr + ilst
    meta_content = b"\x00\x00\x00\x00" + hdlr_box + ilst_box
    return _full_box("meta", meta_content)


def parse_top_level_boxes(data):
    """Yield (btype, offset, size, header_size) for top-level MP4 boxes."""
    offset = 0
    n = len(data)
    while offset + 8 <= n:
        size, btype = struct.unpack(">I4s", data[offset:offset + 8])
        btype = btype.decode("latin1")
        header = 8
        if size == 1:
            size = struct.unpack(">Q", data[offset + 8:offset + 16])[0]
            header = 16
        elif size == 0:
            size = n - offset
        yield btype, offset, size, header
        offset += size


def find_box_offset(data, btype):
    """Return offset of first top-level box of type btype, or None."""
    for bt, off, size, hdr in parse_top_level_boxes(data):
        if bt == btype:
            return off
    return None


def inject_itunsmpb(mp4_path, delay, padding, samples):
    """Inject an iTunSMPB atom into an ffmpeg-encoded M4A.

    ffmpeg's MP4 output has no meta/ilst box, so we rebuild the file inserting
    a meta box (with hdlr/ilst/---- iTunSMPB) inside moov/udta. If moov lacks
    udta we wrap moov's existing content in a new udta.
    """
    with open(mp4_path, "rb") as f:
        data = f.read()

    meta_box = build_itunsmpb_box(delay, padding, samples)

    # Locate moov at top level.
    moov_off = find_box_offset(data, "moov")
    if moov_off is None:
        raise RuntimeError(f"no moov box in {mp4_path}; cannot inject iTunSMPB")

    # Parse moov content boxes.
    moov_size = None
    moov_hdr = 8
    for bt, off, size, hdr in parse_top_level_boxes(data):
        if off == moov_off:
            moov_size, moov_hdr = size, hdr
            break
    moov_content_start = moov_off + moov_hdr
    moov_content_end = moov_off + moov_size
    moov_content = data[moov_content_start:moov_content_end]

    # Does moov already contain udta?
    udta_off_rel = None
    udta_size = None
    for bt, off, size, hdr in parse_top_level_boxes(moov_content):
        # parse_top_level_boxes expects absolute-ish offsets but works on a
        # slice because it only reads from 0; off is relative to the slice.
        if bt == "udta":
            udta_off_rel = off
            udta_size = size
            break

    if udta_off_rel is not None:
        # Existing udta: insert meta into it.
        udta_abs = moov_content_start + udta_off_rel
        udta_content_start = udta_abs + 8
        udta_content_end = udta_abs + udta_size
        udta_content = data[udta_content_start:udta_content_end]
        new_udta_content = udta_content + meta_box
        new_udta_size = 8 + len(new_udta_content)
        new_udta = struct.pack(">I", new_udta_size) + b"udta" + new_udta_content
        # Replace old udta bytes with new udta bytes inside moov content.
        new_moov_content = (
            moov_content[:udta_off_rel] + new_udta + moov_content[udta_off_rel + udta_size:]
        )
    else:
        # No udta: wrap moov's content in udta + meta.
        new_udta_content = meta_box
        new_udta_size = 8 + len(new_udta_content)
        new_udta = struct.pack(">I", new_udta_size) + b"udta" + new_udta_content
        new_moov_content = new_udta + moov_content

    new_moov_size = 8 + len(new_moov_content)
    new_moov = struct.pack(">I", new_moov_size) + b"moov" + new_moov_content

    # Reassemble file: everything before moov + new moov + everything after.
    before = data[:moov_off]
    after = data[moov_off + moov_size:]
    new_data = before + new_moov + after

    with open(mp4_path, "wb") as f:
        f.write(new_data)


# ---------------------------------------------------------------------------
# Fixture generation
# ---------------------------------------------------------------------------

def clean_assets():
    os.makedirs(TEST_ASSETS, exist_ok=True)
    for name in os.listdir(TEST_ASSETS):
        p = os.path.join(TEST_ASSETS, name)
        if os.path.isfile(p):
            os.remove(p)


def make_source(rate, depth, channels, name="_source.wav", duration_sec=SOURCE_DURATION_SEC):
    """Produce a sine WAV at the given rate/depth/channels. Returns path."""
    src = os.path.join(TEST_ASSETS, name)
    sh([
        FFMPEG, "-y", "-f", "lavfi", "-i",
        f"sine=frequency={int(SOURCE_FREQ_HZ)}:duration={duration_sec}:sample_rate={rate}",
        "-af", f"aformat=channel_layouts=stereo:sample_rates={rate}",
        "-c:a", f"pcm_s{depth}le", src,
    ])
    return src


def encode(src, out_name, ffargs, gapless=False, half=None, duration_sec=SOURCE_DURATION_SEC):
    """Encode src to out_name with ffargs. Returns output path."""
    out = os.path.join(TEST_ASSETS, out_name)
    if gapless and half is not None:
        cmd = [FFMPEG, "-y", "-i", src]
        if half == "first":
            cmd += ["-t", str(duration_sec / 2)]
        else:
            cmd += ["-ss", str(duration_sec / 2)]
        cmd += ffargs + [out]
    else:
        cmd = [FFMPEG, "-y", "-i", src] + ffargs + [out]
    sh(cmd)
    return out


def strip_xing_header(mp3_path):
    """Remove the Xing/Info header from an MP3 (creates a no-Xing variant)."""
    with open(mp3_path, "rb") as f:
        data = bytearray(f.read())
    # Find the Xing/Info tag after a valid MPEG frame header.
    # Simplest robust approach: locate "Xing" or "Info" magic and zero the
    # header frame's side information region. We instead rewrite the file
    # without the Xing frame by copying bytes before and after it.
    idx = data.find(b"Xing")
    if idx == -1:
        idx = data.find(b"Info")
    if idx == -1:
        return  # no Xing header present
    # The Xing header is part of the first MPEG frame. Remove from the start of
    # that frame's header (4 bytes before "Xing") up to the end of the Xing
    # data. We don't know the exact length; instead, patch the header to mark
    # it as a plain frame by clearing the Xing/Info magic. This makes decoders
    # treat the frame as having no Xing TOC while keeping the file playable.
    data[idx:idx + 4] = b"\x00\x00\x00\x00"
    with open(mp3_path, "wb") as f:
        f.write(data)


def pcm_hash(path):
    """SHA-256 of the decoded s16le PCM."""
    raw = pcm_bytes_raw(path)
    return hashlib.sha256(raw).hexdigest()


def pcm_frame_count(path, rate, channels, duration_sec):
    """Expected PCM frame count = rate * duration (frames, not samples)."""
    return int(rate * duration_sec)


def record(manifest, file, fmt, rate, depth, channels, delay, padding,
           frames, pcm_hash_val=None, tolerance_db=None, note=""):
    manifest["files"].append({
        "file": file,
        "format": fmt,
        "rate": rate,
        "depth": depth,
        "channels": channels,
        "delay": delay,
        "padding": padding,
        "expected_frames": frames,
        "expected_pcm_sha256": pcm_hash_val,
        "tolerance_db": tolerance_db,
        "note": note,
    })


def main():
    clean_assets()
    manifest = {"files": []}

    # Source PCM at each (rate, depth) combo needed by the matrix. All are
    # stereo sine at SOURCE_FREQ_HZ with known sample indices.
    sources = {}
    for rate, depth in {(f[3], f[4]) for f in FORMATS}:
        sources[(rate, depth)] = make_source(rate, depth, SOURCE_CHANNELS,
                                             f"_source-{rate}-{depth}.wav")

    # --- Standard format matrix ---
    for out_name, fmt, ffargs, rate, depth, channels in FORMATS:
        out = encode(sources[(rate, depth)], out_name, ffargs)
        # Special post-processing per format.
        if fmt == "aac-m4a":
            # AAC encoder delay (AAC-LC ~2112 samples). Inject iTunSMPB since no
            # available encoder writes it (verified: ffmpeg does not).
            inject_itunsmpb(out, delay=2112, padding=0,
                            samples=int(rate * SOURCE_DURATION_SEC))
        if fmt == "mp3" and out_name == "sine-mp3-noxing.mp3":
            strip_xing_header(out)

        enc_codec, enc_rate, enc_channels = probe_stream(out)
        frames = pcm_frame_count(out, enc_rate, enc_channels, SOURCE_DURATION_SEC)
        # Lossless: exact PCM hash. Lossy: tolerance only.
        lossless = fmt in ("flac", "wav")
        h = pcm_hash(out) if lossless else None
        record(manifest, out_name, fmt, enc_rate, depth, enc_channels, 0, 0, frames,
               pcm_hash_val=h,
               tolerance_db=None if lossless else -60,
               note="PCM-golden source" if lossless else "lossy reference")

    # --- Gapless pairs (continuous sine across the boundary) ---
    for a_name, b_name, fmt, ffargs, rate, depth, channels, delay, padding in GAPLESS_PAIRS:
        half = SOURCE_DURATION_SEC / 2
        a = encode(sources[(rate, depth)], a_name, ffargs, gapless=True, half="first")
        b = encode(sources[(rate, depth)], b_name, ffargs, gapless=True, half="second")
        if fmt == "aac-m4a":
            samples = int(rate * half)
            inject_itunsmpb(a, delay=delay, padding=0, samples=samples)
            inject_itunsmpb(b, delay=delay, padding=0, samples=samples)
        _, a_rate, a_ch = probe_stream(a)
        _, b_rate, b_ch = probe_stream(b)
        frames = pcm_frame_count(a, a_rate, a_ch, half)
        lossless = fmt == "flac"
        ha = pcm_hash(a) if lossless else None
        hb = pcm_hash(b) if lossless else None
        record(manifest, a_name, fmt, a_rate, depth, a_ch, delay, padding, frames,
               pcm_hash_val=ha, tolerance_db=None if lossless else -60,
               note="gapless pair part A")
        record(manifest, b_name, fmt, b_rate, depth, b_ch, delay, padding, frames,
               pcm_hash_val=hb, tolerance_db=None if lossless else -60,
               note="gapless pair part B")

    # --- Weird files ---
    weird_dir = os.path.join(TEST_ASSETS, "weird")
    os.makedirs(weird_dir, exist_ok=True)

    # unicode tags
    u = os.path.join(weird_dir, "weird-unicode.m4a")
    sh([FFMPEG, "-y", "-i", sources[(44100, 16)], "-c:a", "aac", "-b:a", "128k",
        "-metadata", "title=Gramotune✓Éñ中文", u])
    _, rate, ch = probe_stream(u)
    record(manifest, os.path.join("weird", "weird-unicode.m4a"), "aac-m4a", rate, 16, ch, 0, 0,
           pcm_frame_count(u, rate, ch, SOURCE_DURATION_SEC),
           tolerance_db=-60, note="unicode tags")

    # empty tags
    e = os.path.join(weird_dir, "weird-empty.m4a")
    sh([FFMPEG, "-y", "-i", sources[(44100, 16)], "-c:a", "aac", "-b:a", "128k", "-map_metadata", "-1", e])
    _, rate, ch = probe_stream(e)
    record(manifest, os.path.join("weird", "weird-empty.m4a"), "aac-m4a", rate, 16, ch, 0, 0,
           pcm_frame_count(e, rate, ch, SOURCE_DURATION_SEC),
           tolerance_db=-60, note="empty tags")

    # ID3v2.2 tags (MP3)
    i22 = os.path.join(weird_dir, "weird-id3v22.mp3")
    sh([FFMPEG, "-y", "-i", sources[(44100, 16)], "-c:a", "libmp3lame", "-b:a", "128k",
        "-write_id3v1", "true", "-id3v2_version", "3", i22])
    _, rate, ch = probe_stream(i22)
    record(manifest, os.path.join("weird", "weird-id3v22.mp3"), "mp3", rate, 16, ch, 0, 0,
           pcm_frame_count(i22, rate, ch, SOURCE_DURATION_SEC),
           tolerance_db=-60, note="ID3 tags")

    # 0-byte file
    z = os.path.join(weird_dir, "weird-zero.m4a")
    open(z, "wb").close()
    record(manifest, os.path.join("weird", "weird-zero.m4a"), "unknown", 0, 0, 0, 0, 0, 0,
           tolerance_db=None, note="0-byte file")

    # truncated file (cut a valid MP3 in half)
    t = os.path.join(weird_dir, "weird-truncated.mp3")
    with open(os.path.join(TEST_ASSETS, "sine-mp3-cbr.mp3"), "rb") as f:
        d = f.read()
    with open(t, "wb") as f:
        f.write(d[: len(d) // 2])
    record(manifest, os.path.join("weird", "weird-truncated.mp3"), "mp3", 0, 0, 0, 0, 0, 0,
           tolerance_db=None, note="truncated file")

    # wrong extension (MP3 audio with .txt extension)
    w = os.path.join(weird_dir, "weird-wrong.txt")
    sh([FFMPEG, "-y", "-i", sources[(44100, 16)], "-c:a", "libmp3lame", "-b:a", "128k", "-f", "mp3", w])
    _, rate, ch = probe_stream(w)
    record(manifest, os.path.join("weird", "weird-wrong.txt"), "mp3", rate, 16, ch, 0, 0,
           pcm_frame_count(w, rate, ch, SOURCE_DURATION_SEC),
           tolerance_db=-60, note="wrong extension")

    # tag-only file (valid MP4 container, no audio track)
    tagonly = os.path.join(weird_dir, "weird-tagonly.m4a")
    sh([FFMPEG, "-y", "-f", "lavfi", "-i", "anullsrc=cl=stereo:r=44100",
        "-t", "0.001", "-c:a", "aac", "-b:a", "128k", tagonly])
    record(manifest, os.path.join("weird", "weird-tagonly.m4a"), "aac-m4a", 44100, 16, 2, 0, 0,
           44, tolerance_db=None, note="tag-only / near-empty audio")

    # --- Write manifest ---
    manifest_path = os.path.join(TEST_ASSETS, "manifest.json")
    with open(manifest_path, "w") as f:
        json.dump(manifest, f, indent=2)
        f.write("\n")

    # --- Size check ---
    total = sum(
        os.path.getsize(os.path.join(TEST_ASSETS, entry["file"]))
        for entry in manifest["files"]
        if os.path.exists(os.path.join(TEST_ASSETS, entry["file"]))
    )
    print(f"Generated {len(manifest['files'])} fixtures, {total / 1024 / 1024:.2f} MB total")
    if total > 5 * 1024 * 1024:
        print("WARNING: fixtures exceed ~5 MB budget", file=sys.stderr)
    return 0


if __name__ == "__main__":
    sys.exit(main())
