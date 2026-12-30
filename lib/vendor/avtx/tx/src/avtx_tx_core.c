#include "avtx_tx.h"

#include <stdlib.h>

static int avtx_tx_is_valid_flags(uint64_t flags)
{
    return !(flags & ~(AVTX_TX_FLAG_UNALIGNED | AVTX_TX_FLAG_FULL_IMDCT));
}

static int avtx_tx_is_valid_stride(ptrdiff_t stride_bytes)
{
    return stride_bytes >= (ptrdiff_t)sizeof(float) &&
        !(stride_bytes % (ptrdiff_t)sizeof(float));
}

static int avtx_tx_output_length(int transform_kind, uint64_t flags, int logical_length)
{
    switch (transform_kind) {
    case AVTX_TX_MDCT_FORWARD:
        return logical_length;
    case AVTX_TX_MDCT_INVERSE:
        return (flags & AVTX_TX_FLAG_FULL_IMDCT) ? logical_length * 2 : logical_length;
    case AVTX_TX_MDCT_INVERSE_FULL:
        return logical_length * 2;
    case AVTX_TX_DCT_FORWARD:
    case AVTX_TX_DCT_INVERSE:
    case AVTX_TX_DST_FORWARD:
    case AVTX_TX_DST_INVERSE:
        return logical_length;
    default:
        return -1;
    }
}

static int avtx_tx_input_length(int transform_kind, int logical_length)
{
    switch (transform_kind) {
    case AVTX_TX_MDCT_FORWARD:
        return logical_length * 2;
    case AVTX_TX_MDCT_INVERSE:
    case AVTX_TX_MDCT_INVERSE_FULL:
    case AVTX_TX_DCT_FORWARD:
    case AVTX_TX_DCT_INVERSE:
    case AVTX_TX_DST_FORWARD:
    case AVTX_TX_DST_INVERSE:
        return logical_length;
    default:
        return -1;
    }
}

static int avtx_tx_dispatch_f32(int transform_kind, uint64_t flags,
    const float* input, int logical_length, float* output)
{
    switch (transform_kind) {
    case AVTX_TX_MDCT_FORWARD:
        return avtx_tx_mdct_forward_f32(input, logical_length, output);
    case AVTX_TX_MDCT_INVERSE:
        if (flags & AVTX_TX_FLAG_FULL_IMDCT) {
            return avtx_tx_mdct_inverse_full_f32(input, logical_length, output);
        }
        return avtx_tx_mdct_inverse_f32(input, logical_length, output);
    case AVTX_TX_MDCT_INVERSE_FULL:
        return avtx_tx_mdct_inverse_full_f32(input, logical_length, output);
    case AVTX_TX_DCT_FORWARD:
        return avtx_tx_dct_forward_f32(input, logical_length, output);
    case AVTX_TX_DCT_INVERSE:
        return avtx_tx_dct_inverse_f32(input, logical_length, output);
    case AVTX_TX_DST_FORWARD:
        return avtx_tx_dst_forward_f32(input, logical_length, output);
    case AVTX_TX_DST_INVERSE:
        return avtx_tx_dst_inverse_f32(input, logical_length, output);
    default:
        return -1;
    }
}

const char* avtx_tx_version(void)
{
    return "avtx-tx-subset-1";
}

int avtx_tx_supports_transform(int transform_kind)
{
    switch (transform_kind) {
    case AVTX_TX_MDCT_FORWARD:
    case AVTX_TX_MDCT_INVERSE:
    case AVTX_TX_MDCT_INVERSE_FULL:
    case AVTX_TX_DCT_FORWARD:
    case AVTX_TX_DCT_INVERSE:
    case AVTX_TX_DST_FORWARD:
    case AVTX_TX_DST_INVERSE:
        return 1;
    default:
        return 0;
    }
}

int avtx_tx_execute_f32(int transform_kind, uint64_t flags,
    const float* input, ptrdiff_t input_stride_bytes, int logical_length,
    float* output, ptrdiff_t output_stride_bytes)
{
    float *input_dense = NULL;
    float *output_dense = NULL;
    ptrdiff_t input_stride;
    ptrdiff_t output_stride;
    int input_length;
    int output_length;
    int ret = -1;

    if (!input || !output || logical_length <= 0 ||
        !avtx_tx_is_valid_flags(flags) ||
        !avtx_tx_is_valid_stride(input_stride_bytes) ||
        !avtx_tx_is_valid_stride(output_stride_bytes)) {
        return -1;
    }

    output_length = avtx_tx_output_length(transform_kind, flags, logical_length);
    input_length = avtx_tx_input_length(transform_kind, logical_length);
    if ((input_length <= 0) || (output_length <= 0)) {
        return -1;
    }

    input_stride = input_stride_bytes / (ptrdiff_t)sizeof(float);
    output_stride = output_stride_bytes / (ptrdiff_t)sizeof(float);

    input_dense = (float*)malloc((size_t)input_length * sizeof(*input_dense));
    output_dense = (float*)malloc((size_t)output_length * sizeof(*output_dense));
    if (!input_dense || !output_dense) {
        goto cleanup;
    }

    for (int index = 0; index < input_length; ++index) {
        input_dense[index] = input[index * input_stride];
    }

    ret = avtx_tx_dispatch_f32(transform_kind, flags, input_dense, logical_length, output_dense);
    if (ret < 0) {
        goto cleanup;
    }

    for (int index = 0; index < output_length; ++index) {
        output[index * output_stride] = output_dense[index];
    }

cleanup:
    free(output_dense);
    free(input_dense);
    return ret;
}