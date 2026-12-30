#ifndef SPECTRUMCORE_AVTX_BRIDGE_H
#define SPECTRUMCORE_AVTX_BRIDGE_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

enum avtx_bridge_transform_kind {
	AVTX_BRIDGE_MDCT_FORWARD = 0,
	AVTX_BRIDGE_MDCT_INVERSE = 1,
	AVTX_BRIDGE_MDCT_INVERSE_FULL = 2,
	AVTX_BRIDGE_DCT_FORWARD = 3,
	AVTX_BRIDGE_DCT_INVERSE = 4,
	AVTX_BRIDGE_DST_FORWARD = 5,
	AVTX_BRIDGE_DST_INVERSE = 6
};

enum avtx_bridge_flags {
	AVTX_BRIDGE_FLAG_NONE = 0,
	AVTX_BRIDGE_FLAG_UNALIGNED = 1ULL << 0,
	AVTX_BRIDGE_FLAG_FULL_IMDCT = 1ULL << 1
};

const char* avtx_bridge_version(void);
int avtx_bridge_api_level(void);
int avtx_bridge_is_stub(void);
int avtx_bridge_supports_transform(int transform_kind);
int avtx_bridge_execute_f32(int transform_kind, uint64_t flags,
	const float* input, ptrdiff_t input_stride_bytes, int logical_length,
	float* output, ptrdiff_t output_stride_bytes);
int avtx_bridge_dct_forward_f32(const float* input, int length, float* output);
int avtx_bridge_dct_inverse_f32(const float* input, int length, float* output);
int avtx_bridge_dst_forward_f32(const float* input, int length, float* output);
int avtx_bridge_dst_inverse_f32(const float* input, int length, float* output);
int avtx_bridge_mdct_forward_f32(const float* input, int coeff_count, float* output);
int avtx_bridge_mdct_inverse_f32(const float* input, int coeff_count, float* output);
int avtx_bridge_mdct_inverse_full_f32(const float* input, int coeff_count, float* output);

#ifdef __cplusplus
}
#endif

#endif
