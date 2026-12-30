# AVTX Vendor Layout

This vendor tree contains a narrow, project-local `tx`-style subset for auxiliary transforms.

- `bridge/` exposes the stable wrapper surface linked from Pascal.
- `tx/` contains the pinned transform subset sources used by the bridge build.

Upstream provenance for the current `tx` subset is documented in `tx/UPSTREAM.md`.

The current subset is intentionally narrow: DCT-II forward, DCT-III inverse, DST-I forward/inverse, MDCT forward, half IMDCT, and full IMDCT for `float` buffers only, plus a bridge-level stride/flags execution surface that mirrors the reduced FFmpeg-style contract.