#include "avtx_tx.h"

#include "avtx_tx_internal.h"

#include <limits.h>
#include <stdlib.h>

static int avtx_tx_dft_forward_inplace(avtx_tx_complex_t* data, int length);

static int avtx_tx_next_power_of_two(int value)
{
    int result = 1;

    if (value <= 0) {
        return -1;
    }

    while (result < value) {
        if (result > (INT_MAX / 2)) {
            return -1;
        }
        result <<= 1;
    }

    return result;
}

static void avtx_tx_fft_inverse_inplace(avtx_tx_complex_t* data, int length)
{
    int index;
    double scale;

    for (index = 0; index < length; ++index) {
        data[index].im = -data[index].im;
    }

    avtx_tx_fft_forward_inplace(data, length);

    scale = 1.0 / (double)length;
    for (index = 0; index < length; ++index) {
        data[index].re *= scale;
        data[index].im = -data[index].im * scale;
    }
}

static int avtx_tx_dft_forward_even_inplace(avtx_tx_complex_t* data, int length)
{
    int index;
    int half_length = length / 2;
    avtx_tx_complex_t* even = NULL;
    avtx_tx_complex_t* odd = NULL;

    even = (avtx_tx_complex_t*)malloc((size_t)half_length * sizeof(*even));
    odd = (avtx_tx_complex_t*)malloc((size_t)half_length * sizeof(*odd));
    if (!even || !odd) {
        free(even);
        free(odd);
        return -1;
    }

    for (index = 0; index < half_length; ++index) {
        even[index] = data[index * 2];
        odd[index] = data[(index * 2) + 1];
    }

    if ((avtx_tx_dft_forward_inplace(even, half_length) != 0) ||
        (avtx_tx_dft_forward_inplace(odd, half_length) != 0)) {
        free(even);
        free(odd);
        return -1;
    }

    for (index = 0; index < half_length; ++index) {
        double angle = (-2.0 * AVTX_TX_PI * (double)index) / (double)length;
        double tw_re = cos(angle);
        double tw_im = sin(angle);
        double odd_re = odd[index].re;
        double odd_im = odd[index].im;
        double t_re = (tw_re * odd_re) - (tw_im * odd_im);
        double t_im = (tw_re * odd_im) + (tw_im * odd_re);
        double e_re = even[index].re;
        double e_im = even[index].im;

        data[index].re = e_re + t_re;
        data[index].im = e_im + t_im;
        data[index + half_length].re = e_re - t_re;
        data[index + half_length].im = e_im - t_im;
    }

    free(even);
    free(odd);
    return 0;
}

static int avtx_tx_dft_forward_bluestein_inplace(avtx_tx_complex_t* data, int length)
{
    int index;
    int conv_length;
    avtx_tx_complex_t* chirp = NULL;
    avtx_tx_complex_t* kernel = NULL;
    avtx_tx_complex_t* signal = NULL;

    conv_length = avtx_tx_next_power_of_two((length * 2) - 1);
    if (conv_length <= 0) {
        return -1;
    }

    signal = (avtx_tx_complex_t*)calloc((size_t)conv_length, sizeof(*signal));
    kernel = (avtx_tx_complex_t*)calloc((size_t)conv_length, sizeof(*kernel));
    chirp = (avtx_tx_complex_t*)malloc((size_t)length * sizeof(*chirp));
    if (!signal || !kernel || !chirp) {
        free(signal);
        free(kernel);
        free(chirp);
        return -1;
    }

    for (index = 0; index < length; ++index) {
        double angle = AVTX_TX_PI * ((double)index * (double)index / (double)length);
        chirp[index].re = cos(angle);
        chirp[index].im = sin(angle);

        signal[index].re =
            (data[index].re * chirp[index].re) +
            (data[index].im * chirp[index].im);
        signal[index].im =
            (data[index].im * chirp[index].re) -
            (data[index].re * chirp[index].im);

        kernel[index].re = chirp[index].re;
        kernel[index].im = chirp[index].im;
        if (index != 0) {
            kernel[conv_length - index].re = chirp[index].re;
            kernel[conv_length - index].im = chirp[index].im;
        }
    }

    avtx_tx_fft_forward_inplace(signal, conv_length);
    avtx_tx_fft_forward_inplace(kernel, conv_length);

    for (index = 0; index < conv_length; ++index) {
        double s_re = signal[index].re;
        double s_im = signal[index].im;
        double k_re = kernel[index].re;
        double k_im = kernel[index].im;

        signal[index].re = (s_re * k_re) - (s_im * k_im);
        signal[index].im = (s_re * k_im) + (s_im * k_re);
    }

    avtx_tx_fft_inverse_inplace(signal, conv_length);

    for (index = 0; index < length; ++index) {
        data[index].re =
            (signal[index].re * chirp[index].re) +
            (signal[index].im * chirp[index].im);
        data[index].im =
            (signal[index].im * chirp[index].re) -
            (signal[index].re * chirp[index].im);
    }

    free(signal);
    free(kernel);
    free(chirp);
    return 0;
}

static int avtx_tx_dft_forward_inplace(avtx_tx_complex_t* data, int length)
{
    if (avtx_tx_is_power_of_two(length)) {
        avtx_tx_fft_forward_inplace(data, length);
        return 0;
    }

    if ((length % 2) == 0) {
        return avtx_tx_dft_forward_even_inplace(data, length);
    }

    return avtx_tx_dft_forward_bluestein_inplace(data, length);
}

static int avtx_tx_dct_forward_naive_f32(const float* input, int length, float* output)
{
    int coeff_index;

    for (coeff_index = 0; coeff_index < length; ++coeff_index) {
        int sample_index;
        double sum = 0.0;

        for (sample_index = 0; sample_index < length; ++sample_index) {
            sum += (double)input[sample_index] *
                avtx_tx_dct_forward_term(sample_index, coeff_index, length);
        }

        output[coeff_index] = (float)sum;
    }

    return 0;
}

static int avtx_tx_dct_forward_fft_f32(const float* input, int length, float* output)
{
    int coeff_index;
    int fft_length = length * 2;
    avtx_tx_complex_t* spectrum = NULL;

    spectrum = (avtx_tx_complex_t*)malloc((size_t)fft_length * sizeof(*spectrum));
    if (!spectrum) {
        return -1;
    }

    for (int sample_index = 0; sample_index < length; ++sample_index) {
        double value = (double)input[sample_index];
        spectrum[sample_index].re = value;
        spectrum[sample_index].im = 0.0;
        spectrum[fft_length - 1 - sample_index].re = value;
        spectrum[fft_length - 1 - sample_index].im = 0.0;
    }

    avtx_tx_fft_forward_inplace(spectrum, fft_length);

    for (coeff_index = 0; coeff_index < length; ++coeff_index) {
        double phase = (AVTX_TX_PI / (2.0 * (double)length)) * (double)coeff_index;
        double tw_re = cos(phase);
        double tw_im = -sin(phase);
        double rotated =
            (spectrum[coeff_index].re * tw_re) -
            (spectrum[coeff_index].im * tw_im);

        output[coeff_index] = (float)(0.5 * rotated);
    }

    free(spectrum);
    return 0;
}

int avtx_tx_dct_forward_f32(const float* input, int length, float* output)
{
    if (!avtx_tx_validate_transform_io(input, length, output)) {
        return -1;
    }

    if (avtx_tx_is_power_of_two(length)) {
        int status = avtx_tx_dct_forward_fft_f32(input, length, output);
        if (status == 0) {
            return 0;
        }
    }

    return avtx_tx_dct_forward_naive_f32(input, length, output);
}

int avtx_tx_dct_inverse_f32(const float* input, int length, float* output)
{
    int sample_index;

    if (!avtx_tx_validate_transform_io(input, length, output)) {
        return -1;
    }

    for (sample_index = 0; sample_index < length; ++sample_index) {
        int coeff_index;
        double sum = (double)input[0] * 0.5;

        for (coeff_index = 1; coeff_index < length; ++coeff_index) {
            sum += (double)input[coeff_index] *
                avtx_tx_dct_inverse_term(coeff_index, sample_index, length);
        }

        output[sample_index] = (float)sum;
    }

    return 0;
}

static int avtx_tx_dst_forward_naive_f32(const float* input, int length, float* output)
{
    int coeff_index;

    for (coeff_index = 0; coeff_index < length; ++coeff_index) {
        int sample_index;
        double sum = 0.0;

        for (sample_index = 0; sample_index < length; ++sample_index) {
            sum += (double)input[sample_index] *
                avtx_tx_dst_forward_term(sample_index, coeff_index, length);
        }

        output[coeff_index] = (float)sum;
    }

    return 0;
}

static int avtx_tx_dst_forward_fft_f32(const float* input, int length, float* output)
{
    int sample_index;
    int coeff_index;
    int fft_length = (length + 1) * 2;
    avtx_tx_complex_t* signal = NULL;

    signal = (avtx_tx_complex_t*)calloc((size_t)fft_length, sizeof(*signal));
    if (!signal) {
        return -1;
    }

    for (sample_index = 0; sample_index < length; ++sample_index) {
        int positive_index = sample_index + 1;
        int mirrored_index = fft_length - positive_index;
        double value = (double)input[sample_index];

        signal[positive_index].re = value;
        signal[positive_index].im = 0.0;
        signal[mirrored_index].re = -value;
        signal[mirrored_index].im = 0.0;
    }

    if (avtx_tx_dft_forward_inplace(signal, fft_length) != 0) {
        free(signal);
        return -1;
    }

    for (coeff_index = 0; coeff_index < length; ++coeff_index) {
        output[coeff_index] = (float)(-0.5 * signal[coeff_index + 1].im);
    }

    free(signal);
    return 0;
}

int avtx_tx_dst_forward_f32(const float* input, int length, float* output)
{
    if (!avtx_tx_validate_transform_io(input, length, output)) {
        return -1;
    }

    if (length >= 8) {
        int status = avtx_tx_dst_forward_fft_f32(input, length, output);
        if (status == 0) {
            return 0;
        }
    }

    return avtx_tx_dst_forward_naive_f32(input, length, output);
}

int avtx_tx_dst_inverse_f32(const float* input, int length, float* output)
{
    int sample_index;
    double scale = 2.0 / (double)(length + 1);

    if (!avtx_tx_validate_transform_io(input, length, output)) {
        return -1;
    }

    if (length >= 8) {
        int status = avtx_tx_dst_forward_fft_f32(input, length, output);
        if (status == 0) {
            for (sample_index = 0; sample_index < length; ++sample_index) {
                output[sample_index] = (float)(scale * (double)output[sample_index]);
            }
            return 0;
        }
    }

    for (sample_index = 0; sample_index < length; ++sample_index) {
        int coeff_index;
        double sum = 0.0;

        for (coeff_index = 0; coeff_index < length; ++coeff_index) {
            sum += (double)input[coeff_index] *
                avtx_tx_dst_inverse_term(coeff_index, sample_index, length);
        }

        output[sample_index] = (float)(scale * sum);
    }

    return 0;
}
