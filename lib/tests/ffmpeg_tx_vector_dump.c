#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "libavutil/error.h"
#include "libavutil/mem.h"
#include "libavutil/cpu.h"
#include "libavutil/tx.h"

typedef struct case_template_t {
    const char* name;
    enum AVTXType type;
    int inverse;
    int full_imdct;
    int ff_input_padding;
    int ff_output_padding;
} case_template_t;

typedef struct case_run_t {
    const char* name;
    enum AVTXType type;
    int inverse;
    int full_imdct;
    int use_dst_inverse_compat;
    int logical_length;
    int input_length;
    int output_length;
    int ff_output_length;
    int output_offset;
    float scale;
    int ff_input_padding;
    int ff_output_padding;
} case_run_t;

static void fill_input(float* dst, int count, int seed)
{
    int i;
    for (i = 0; i < count; ++i) {
        double angle1 = (seed + 1) * (i + 1) * 0.173;
        double angle2 = (seed + 3) * (i + 1.5) * 0.119;
        double bias = ((i % 5) - 2) * 0.03125;
        dst[i] = (float)(0.45 * sin(angle1) + 0.35 * cos(angle2) + bias);
    }
}

static int run_ffmpeg_case(const case_run_t* tc, const float* input, float* output)
{
    AVTXContext* ctx = NULL;
    av_tx_fn tx = NULL;
    float init_scale = 1.0f;
    uint64_t flags = 0;
    float* ff_input = NULL;
    int init_inverse = tc->inverse;
    int ff_input_count = tc->input_length + tc->ff_input_padding;
    int err;

    if (tc->full_imdct) {
        flags |= AV_TX_FULL_IMDCT;
    }
    if (tc->use_dst_inverse_compat) {
        init_inverse = 0;
    }

    err = av_tx_init(&ctx, &tx, tc->type, init_inverse, tc->logical_length, &init_scale, flags);
    if (err < 0) {
        char errbuf[128];
        av_strerror(err, errbuf, sizeof(errbuf));
        fprintf(stderr, "av_tx_init failed for %s len=%d: %s (%d)\n",
            tc->name, tc->logical_length, errbuf, err);
        return 1;
    }

    ff_input = (float*)av_calloc((size_t)ff_input_count, sizeof(float));
    if (!ff_input) {
        fprintf(stderr, "Out of memory in ffmpeg case %s len=%d\n",
            tc->name, tc->logical_length);
        av_tx_uninit(&ctx);
        return 1;
    }

    memcpy(ff_input, input, (size_t)tc->input_length * sizeof(float));
    tx(ctx, output, ff_input, sizeof(float));

    if (tc->scale != 1.0f) {
        int out_index;
        for (out_index = 0; out_index < tc->ff_output_length; ++out_index) {
            output[out_index] *= tc->scale;
        }
    }

    av_free(ff_input);
    av_tx_uninit(&ctx);
    return 0;
}

static void print_case_line(const case_run_t* tc, const float* values)
{
    int i;

    printf("CASE\t%s\t%d\t", tc->name, tc->logical_length);
    for (i = 0; i < tc->output_length; ++i) {
        printf("%.9f", values[i]);
        if (i + 1 < tc->output_length) {
            printf(",");
        }
    }
    printf("\n");
}

int main(int argc, char** argv)
{
    static const int lengths[] = {4, 8, 16};
    static const case_template_t templates[] = {
        {"dct-forward", AV_TX_FLOAT_DCT, 0, 0, 0, 0},
        {"dst-forward", AV_TX_FLOAT_DST_I, 0, 0, 0, 0},
        {"dst-inverse", AV_TX_FLOAT_DST_I, 1, 0, 0, 0},
        {"mdct-forward", AV_TX_FLOAT_MDCT, 0, 0, 0, 0},
        {"imdct-half", AV_TX_FLOAT_MDCT, 1, 0, 0, 0},
        {"imdct-full", AV_TX_FLOAT_MDCT, 1, 1, 0, 0}
    };

    int ti;
    int li;
    const char* requested_case = NULL;
    int requested_length = 0;
    int matched_template_count = 0;

    if (argc > 1 && argv[1] && argv[1][0] != '\0') {
        requested_case = argv[1];
    }
    if (argc > 2 && argv[2] && argv[2][0] != '\0') {
        requested_length = atoi(argv[2]);
        if (requested_length <= 0) {
            fprintf(stderr, "Invalid length filter: %s\n", argv[2]);
            return 1;
        }
    }

    /* Force scalar FFmpeg tx path to avoid platform-specific SIMD crashes (notably full IMDCT len=4). */
    av_force_cpu_flags(0);

    printf("META\tbackend\tffmpeg-tx\n");

    for (ti = 0; ti < (int)(sizeof(templates) / sizeof(templates[0])); ++ti) {
        if (requested_case && strcmp(requested_case, templates[ti].name) != 0) {
            continue;
        }

        ++matched_template_count;
        for (li = 0; li < (int)(sizeof(lengths) / sizeof(lengths[0])); ++li) {
            case_run_t tc;
            float* input = NULL;
            float* output = NULL;
            int outputAllocLength;

            if (requested_length > 0 && lengths[li] != requested_length) {
                continue;
            }

            tc.name = templates[ti].name;
            tc.type = templates[ti].type;
            tc.inverse = templates[ti].inverse;
            tc.full_imdct = templates[ti].full_imdct;
            tc.use_dst_inverse_compat = 0;
            tc.logical_length = lengths[li];

            tc.scale = 1.0f;
            tc.output_offset = 0;
            tc.ff_input_padding = templates[ti].ff_input_padding;
            tc.ff_output_padding = templates[ti].ff_output_padding;

            if (strcmp(tc.name, "mdct-forward") == 0) {
                tc.input_length = tc.logical_length * 2;
                tc.output_length = tc.logical_length;
                tc.ff_output_length = tc.output_length;
            } else if (strcmp(tc.name, "imdct-half") == 0) {
                tc.input_length = tc.logical_length;
                tc.output_length = tc.logical_length;
                tc.ff_output_length = tc.output_length;
                tc.scale = (float)(-2.0 / (double)tc.logical_length);
            } else if (strcmp(tc.name, "imdct-full") == 0) {
                tc.input_length = tc.logical_length;
                tc.output_length = tc.logical_length * 2;
                tc.ff_output_length = tc.output_length;
                tc.scale = (float)(-2.0 / (double)tc.logical_length);
            } else if (strcmp(tc.name, "dst-forward") == 0) {
                tc.input_length = tc.logical_length;
                tc.output_length = tc.logical_length;
                tc.ff_output_length = 2 * (tc.logical_length + 1);
                tc.scale = 0.5f;
            } else if (strcmp(tc.name, "dst-inverse") == 0) {
                tc.input_length = tc.logical_length;
                tc.output_length = tc.logical_length;
                tc.ff_output_length = 2 * (tc.logical_length + 1);
                tc.use_dst_inverse_compat = 1;
                tc.scale = (float)(1.0 / (double)(tc.logical_length + 1));
            } else {
                tc.input_length = tc.logical_length;
                tc.output_length = tc.logical_length;
                tc.ff_output_length = tc.output_length;
                if (strcmp(tc.name, "dct-forward") == 0) {
                    tc.scale = 0.5f;
                }
            }

            outputAllocLength = tc.ff_output_length + tc.ff_output_padding;

            input = (float*)av_malloc_array((size_t)tc.input_length, sizeof(float));
            output = (float*)av_calloc((size_t)outputAllocLength, sizeof(float));
            if (!input || !output) {
                fprintf(stderr, "Out of memory while allocating %s len=%d\n",
                    tc.name, tc.logical_length);
                av_free(input);
                av_free(output);
                return 1;
            }

            fprintf(stderr,
                "TRACE\tcase=%s\tlen=%d\tin=%d\tout=%d\tinv=%d\tfull=%d\tscale=%.9f\n",
                tc.name,
                tc.logical_length,
                tc.input_length,
                tc.ff_output_length,
                tc.inverse,
                tc.full_imdct,
                tc.scale);
            fflush(stderr);

            fill_input(input, tc.input_length, (ti * 100) + li + 7);
            if (run_ffmpeg_case(&tc, input, output) != 0) {
                av_free(input);
                av_free(output);
                return 1;
            }

            print_case_line(&tc, output + tc.output_offset);

            av_free(input);
            av_free(output);
        }
    }

    if (requested_case && matched_template_count == 0) {
        fprintf(stderr, "Unknown case filter: %s\n", requested_case);
        return 1;
    }

    return 0;
}
