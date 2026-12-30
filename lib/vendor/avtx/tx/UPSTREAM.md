# Upstream Pin

Reference upstream: FFmpeg `n6.1`

Pinned upstream files for API and implementation shape:
- `https://raw.githubusercontent.com/FFmpeg/FFmpeg/n6.1/libavutil/tx.h`
- `https://raw.githubusercontent.com/FFmpeg/FFmpeg/n6.1/libavutil/tx.c`
- `https://raw.githubusercontent.com/FFmpeg/FFmpeg/n6.1/libavutil/tx_priv.h`

Current local subset policy:
- keep the stable Pascal/C bridge contract in `vendor/avtx/bridge/`;
- keep only the float real-to-real subset needed by SpectrumCore auxiliary transforms;
- align semantics with FFmpeg public `tx.h` for `AV_TX_FLOAT_MDCT`, `AV_TX_FLOAT_DCT`, and `AV_TX_FLOAT_DST_I`;
- model both default half-length IMDCT and explicit `AV_TX_FULL_IMDCT` shape in the local subset.
- model a reduced runtime contract with explicit stride bytes and a small flag set (`UNALIGNED`, `FULL_IMDCT`) instead of only compact helper entrypoints.

Why this is a reduced subset instead of a verbatim `libavutil/tx` import:
- upstream `tx.c` depends on a wider `libavutil` internal graph, including `avassert.h`, `intmath.h`, `cpu.h`, `qsort.h`, `bprint.h`, `thread.h`, `mem_internal.h`, `common.h`, and `attributes.h`;
- pulling that full dependency surface into `SpectrumCore/lib/vendor` would be a much larger vendoring step than the current auxiliary-transform requirement needs.

Consequence:
- the current `vendor/avtx/tx/` subtree is pinned against FFmpeg `n6.1` public semantics and naming, but intentionally remains a narrow project-local subset.