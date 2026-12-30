#ifndef SPECTRUMCORE_AVTX_TX_H
#define SPECTRUMCORE_AVTX_TX_H

/*
 * Narrow SpectrumCore subset pinned against FFmpeg n6.1 libavutil/tx public
 * semantics for float DCT/DST-I/MDCT transforms, including inverse variants
 * and full-IMDCT shape selection. See UPSTREAM.md for origin.
 */

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

enum avtx_tx_transform_kind {
    AVTX_TX_MDCT_FORWARD = 0,
    AVTX_TX_MDCT_INVERSE = 1,
    AVTX_TX_MDCT_INVERSE_FULL = 2,
    AVTX_TX_DCT_FORWARD = 3,
    AVTX_TX_DCT_INVERSE = 4,
    AVTX_TX_DST_FORWARD = 5,
    AVTX_TX_DST_INVERSE = 6
};

enum avtx_tx_flags {
    AVTX_TX_FLAG_NONE = 0,
    AVTX_TX_FLAG_UNALIGNED = 1ULL << 0,
    AVTX_TX_FLAG_FULL_IMDCT = 1ULL << 1
};

const char* avtx_tx_version(void);
int avtx_tx_supports_transform(int transform_kind);
int avtx_tx_execute_f32(int transform_kind, uint64_t flags,
    const float* input, ptrdiff_t input_stride_bytes, int logical_length,
    float* output, ptrdiff_t output_stride_bytes);
int avtx_tx_dct_forward_f32(const float* input, int length, float* output);
int avtx_tx_dct_inverse_f32(const float* input, int length, float* output);
int avtx_tx_dst_forward_f32(const float* input, int length, float* output);
int avtx_tx_dst_inverse_f32(const float* input, int length, float* output);
int avtx_tx_mdct_forward_f32(const float* input, int coeff_count, float* output);
int avtx_tx_mdct_inverse_f32(const float* input, int coeff_count, float* output);
int avtx_tx_mdct_inverse_full_f32(const float* input, int coeff_count, float* output);

#ifdef __cplusplus
}
#endif

#endif