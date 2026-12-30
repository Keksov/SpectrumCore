#include "avtx_bridge.h"
#include "avtx_tx.h"

#define AVTX_BRIDGE_API_LEVEL_CURRENT 5
#define AVTX_BRIDGE_VERSION_STRING "avtx-bridge-tx-subset-3"

const char* avtx_bridge_version(void)
{
    return AVTX_BRIDGE_VERSION_STRING;
}

int avtx_bridge_api_level(void)
{
    return AVTX_BRIDGE_API_LEVEL_CURRENT;
}

int avtx_bridge_is_stub(void)
{
    return 0;
}

int avtx_bridge_supports_transform(int transform_kind)
{
    return avtx_tx_supports_transform(transform_kind);
}

int avtx_bridge_execute_f32(int transform_kind, uint64_t flags,
    const float* input, ptrdiff_t input_stride_bytes, int logical_length,
    float* output, ptrdiff_t output_stride_bytes)
{
    return avtx_tx_execute_f32(transform_kind, flags, input,
        input_stride_bytes, logical_length, output, output_stride_bytes);
}

int avtx_bridge_dct_forward_f32(const float* input, int length, float* output)
{
    return avtx_tx_dct_forward_f32(input, length, output);
}

int avtx_bridge_dct_inverse_f32(const float* input, int length, float* output)
{
    return avtx_tx_dct_inverse_f32(input, length, output);
}

int avtx_bridge_dst_forward_f32(const float* input, int length, float* output)
{
    return avtx_tx_dst_forward_f32(input, length, output);
}

int avtx_bridge_dst_inverse_f32(const float* input, int length, float* output)
{
    return avtx_tx_dst_inverse_f32(input, length, output);
}

int avtx_bridge_mdct_forward_f32(const float* input, int coeff_count, float* output)
{
    return avtx_tx_mdct_forward_f32(input, coeff_count, output);
}

int avtx_bridge_mdct_inverse_f32(const float* input, int coeff_count, float* output)
{
    return avtx_tx_mdct_inverse_f32(input, coeff_count, output);
}

int avtx_bridge_mdct_inverse_full_f32(const float* input, int coeff_count, float* output)
{
    return avtx_tx_mdct_inverse_full_f32(input, coeff_count, output);
}
