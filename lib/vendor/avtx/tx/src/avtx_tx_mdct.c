#include "avtx_tx.h"

#include "avtx_tx_internal.h"

#include <stdlib.h>

static int avtx_tx_mdct_forward_naive_f32(const float* input, int coeff_count, float* output)
{
    int coeff_index;
    int sample_count = coeff_count * 2;

    for (coeff_index = 0; coeff_index < coeff_count; ++coeff_index) {
        int sample_index;
        double sum = 0.0;

        for (sample_index = 0; sample_index < sample_count; ++sample_index) {
            sum += (double)input[sample_index] *
                avtx_tx_mdct_term(sample_index, coeff_index, coeff_count);
        }

        output[coeff_index] = (float)sum;
    }

    return 0;
}

static int avtx_tx_mdct_inverse_naive_f32(const float* input, int coeff_count, float* output)
{
    int sample_index;
    int sample_offset = coeff_count / 2;
    double scale = 2.0 / (double)coeff_count;

    for (sample_index = 0; sample_index < coeff_count; ++sample_index) {
        int coeff_index;
        int full_index = sample_offset + sample_index;
        double sum = 0.0;

        for (coeff_index = 0; coeff_index < coeff_count; ++coeff_index) {
            sum += (double)input[coeff_index] *
                avtx_tx_mdct_term(full_index, coeff_index, coeff_count);
        }

        output[sample_index] = (float)(scale * sum);
    }

    return 0;
}

static int avtx_tx_mdct_inverse_full_naive_f32(const float* input, int coeff_count, float* output)
{
    int sample_index;
    int sample_count = coeff_count * 2;
    double scale = 2.0 / (double)coeff_count;

    for (sample_index = 0; sample_index < sample_count; ++sample_index) {
        int coeff_index;
        double sum = 0.0;

        for (coeff_index = 0; coeff_index < coeff_count; ++coeff_index) {
            sum += (double)input[coeff_index] *
                avtx_tx_mdct_term(sample_index, coeff_index, coeff_count);
        }

        output[sample_index] = (float)(scale * sum);
    }

    return 0;
}

static int avtx_tx_mdct_forward_fft_f32(const float* input, int coeff_count, float* output)
{
    int coeff_index;
    int sample_count = coeff_count * 2;
    avtx_tx_complex_t* spectrum = NULL;

    spectrum = (avtx_tx_complex_t*)malloc((size_t)sample_count * sizeof(*spectrum));
    if (!spectrum) {
        return -1;
    }

    for (int sample_index = 0; sample_index < sample_count; ++sample_index) {
        double phase = (AVTX_TX_PI / (2.0 * (double)coeff_count)) *
            ((double)sample_index + 0.5 + ((double)coeff_count / 2.0));
        double tw_re = cos(phase);
        double tw_im = -sin(phase);
        double value = (double)input[sample_index];

        spectrum[sample_index].re = value * tw_re;
        spectrum[sample_index].im = value * tw_im;
    }

    avtx_tx_fft_forward_inplace(spectrum, sample_count);

    for (coeff_index = 0; coeff_index < coeff_count; ++coeff_index) {
        double phase_shift = (AVTX_TX_PI / (double)coeff_count) *
            ((double)coeff_index * (0.5 + ((double)coeff_count / 2.0)));
        double tw_re = cos(phase_shift);
        double tw_im = -sin(phase_shift);

        output[coeff_index] = (float)(
            (spectrum[coeff_index].re * tw_re) -
            (spectrum[coeff_index].im * tw_im));
    }

    free(spectrum);
    return 0;
}

static int avtx_tx_mdct_inverse_full_fft_f32(const float* input, int coeff_count, float* output)
{
    int sample_index;
    int sample_count = coeff_count * 2;
    double scale = 2.0 / (double)coeff_count;
    avtx_tx_complex_t* spectrum = NULL;

    spectrum = (avtx_tx_complex_t*)malloc((size_t)sample_count * sizeof(*spectrum));
    if (!spectrum) {
        return -1;
    }

    for (int coeff_index = 0; coeff_index < coeff_count; ++coeff_index) {
        double phase_shift = (AVTX_TX_PI / (double)coeff_count) *
            ((double)coeff_index * (0.5 + ((double)coeff_count / 2.0)));
        double tw_re = cos(phase_shift);
        double tw_im = -sin(phase_shift);
        double value = (double)input[coeff_index];

        spectrum[coeff_index].re = value * tw_re;
        spectrum[coeff_index].im = value * tw_im;
    }
    for (sample_index = coeff_count; sample_index < sample_count; ++sample_index) {
        spectrum[sample_index].re = 0.0;
        spectrum[sample_index].im = 0.0;
    }

    avtx_tx_fft_forward_inplace(spectrum, sample_count);

    for (sample_index = 0; sample_index < sample_count; ++sample_index) {
        double phase = (AVTX_TX_PI / (2.0 * (double)coeff_count)) *
            ((double)sample_index + 0.5 + ((double)coeff_count / 2.0));
        double tw_re = cos(phase);
        double tw_im = -sin(phase);
        double value_re =
            (spectrum[sample_index].re * tw_re) -
            (spectrum[sample_index].im * tw_im);

        output[sample_index] = (float)(scale * value_re);
    }

    free(spectrum);
    return 0;
}

static int avtx_tx_mdct_inverse_fft_f32(const float* input, int coeff_count, float* output)
{
    int sample_index;
    int sample_count = coeff_count * 2;
    int sample_offset = coeff_count / 2;
    float* full_output = NULL;
    int status;

    full_output = (float*)malloc((size_t)sample_count * sizeof(*full_output));
    if (!full_output) {
        return -1;
    }

    status = avtx_tx_mdct_inverse_full_fft_f32(input, coeff_count, full_output);
    if (status != 0) {
        free(full_output);
        return status;
    }

    for (sample_index = 0; sample_index < coeff_count; ++sample_index) {
        output[sample_index] = full_output[sample_offset + sample_index];
    }

    free(full_output);
    return 0;
}

int avtx_tx_mdct_forward_f32(const float* input, int coeff_count, float* output)
{
    if (!avtx_tx_validate_transform_io(input, coeff_count, output)) {
        return -1;
    }

    if (avtx_tx_is_power_of_two(coeff_count)) {
        int status = avtx_tx_mdct_forward_fft_f32(input, coeff_count, output);
        if (status == 0) {
            return 0;
        }
    }

    return avtx_tx_mdct_forward_naive_f32(input, coeff_count, output);
}

int avtx_tx_mdct_inverse_f32(const float* input, int coeff_count, float* output)
{
    if (!avtx_tx_validate_transform_io(input, coeff_count, output)) {
        return -1;
    }

    if (avtx_tx_is_power_of_two(coeff_count)) {
        int status = avtx_tx_mdct_inverse_fft_f32(input, coeff_count, output);
        if (status == 0) {
            return 0;
        }
    }

    return avtx_tx_mdct_inverse_naive_f32(input, coeff_count, output);
}

int avtx_tx_mdct_inverse_full_f32(const float* input, int coeff_count, float* output)
{
    if (!avtx_tx_validate_transform_io(input, coeff_count, output)) {
        return -1;
    }

    if (avtx_tx_is_power_of_two(coeff_count)) {
        int status = avtx_tx_mdct_inverse_full_fft_f32(input, coeff_count, output);
        if (status == 0) {
            return 0;
        }
    }

    return avtx_tx_mdct_inverse_full_naive_f32(input, coeff_count, output);
}
