#ifndef SPECTRUMCORE_AVTX_TX_INTERNAL_H
#define SPECTRUMCORE_AVTX_TX_INTERNAL_H

#include <math.h>

#define AVTX_TX_PI 3.14159265358979323846

typedef struct avtx_tx_complex_t {
    double re;
    double im;
} avtx_tx_complex_t;

static inline int avtx_tx_validate_transform_io(const float* input, int count, float* output)
{
    return input != 0 && output != 0 && count > 0;
}

static inline int avtx_tx_is_power_of_two(int value)
{
    return value > 0 && ((value & (value - 1)) == 0);
}

static inline void avtx_tx_fft_forward_inplace(avtx_tx_complex_t* data, int length)
{
    int index;
    int bit_reversed = 0;

    for (index = 1; index < length; ++index) {
        int bit = length >> 1;
        while (bit_reversed & bit) {
            bit_reversed ^= bit;
            bit >>= 1;
        }
        bit_reversed ^= bit;

        if (index < bit_reversed) {
            avtx_tx_complex_t temp = data[index];
            data[index] = data[bit_reversed];
            data[bit_reversed] = temp;
        }
    }

    for (int block = 2; block <= length; block <<= 1) {
        int half = block >> 1;
        double block_angle = -2.0 * AVTX_TX_PI / (double)block;

        for (int start = 0; start < length; start += block) {
            for (int butterfly = 0; butterfly < half; ++butterfly) {
                int even_index = start + butterfly;
                int odd_index = even_index + half;
                double angle = block_angle * (double)butterfly;
                double tw_re = cos(angle);
                double tw_im = sin(angle);
                double odd_re = data[odd_index].re;
                double odd_im = data[odd_index].im;
                double t_re = (tw_re * odd_re) - (tw_im * odd_im);
                double t_im = (tw_re * odd_im) + (tw_im * odd_re);
                double e_re = data[even_index].re;
                double e_im = data[even_index].im;

                data[even_index].re = e_re + t_re;
                data[even_index].im = e_im + t_im;
                data[odd_index].re = e_re - t_re;
                data[odd_index].im = e_im - t_im;
            }
        }
    }
}

static inline double avtx_tx_dct_forward_term(int sample_index, int coeff_index, int length)
{
    return cos((AVTX_TX_PI / (double)length) * (((double)sample_index + 0.5) * (double)coeff_index));
}

static inline double avtx_tx_dct_inverse_term(int coeff_index, int sample_index, int length)
{
    return cos((AVTX_TX_PI / (double)length) * ((double)coeff_index * ((double)sample_index + 0.5)));
}

static inline double avtx_tx_dst_forward_term(int sample_index, int coeff_index, int length)
{
    return sin((AVTX_TX_PI / (double)(length + 1)) * (((double)sample_index + 1.0) * ((double)coeff_index + 1.0)));
}

static inline double avtx_tx_dst_inverse_term(int coeff_index, int sample_index, int length)
{
    return sin((AVTX_TX_PI / (double)(length + 1)) * (((double)sample_index + 1.0) * ((double)coeff_index + 1.0)));
}

static inline double avtx_tx_mdct_term(int sample_index, int coeff_index, int coeff_count)
{
    return cos((AVTX_TX_PI / (double)coeff_count) *
        (((double)sample_index + 0.5 + ((double)coeff_count / 2.0)) * ((double)coeff_index + 0.5)));
}

#endif