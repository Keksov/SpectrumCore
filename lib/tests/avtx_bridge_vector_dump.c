#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "avtx_bridge.h"

typedef struct case_template_t {
    const char* name;
    int bridge_kind;
    int full_imdct;
} case_template_t;

typedef struct case_run_t {
    const char* name;
    int bridge_kind;
    int full_imdct;
    int logical_length;
    int input_length;
    int output_length;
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

static int run_bridge_case(const case_run_t* tc, const float* input, float* output)
{
    uint64_t flags = AVTX_BRIDGE_FLAG_NONE;
    int status;

    if (tc->full_imdct) {
        flags |= AVTX_BRIDGE_FLAG_FULL_IMDCT;
    }

    status = avtx_bridge_execute_f32(
        tc->bridge_kind,
        flags,
        input,
        sizeof(float),
        tc->logical_length,
        output,
        sizeof(float));

    if (status != 0) {
        fprintf(stderr, "avtx_bridge_execute_f32 failed for %s len=%d: status=%d\n",
            tc->name, tc->logical_length, status);
        return 1;
    }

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
        {"dct-forward", AVTX_BRIDGE_DCT_FORWARD, 0},
        {"dst-forward", AVTX_BRIDGE_DST_FORWARD, 0},
        {"dst-inverse", AVTX_BRIDGE_DST_INVERSE, 0},
        {"mdct-forward", AVTX_BRIDGE_MDCT_FORWARD, 0},
        {"imdct-half", AVTX_BRIDGE_MDCT_INVERSE, 0},
        {"imdct-full", AVTX_BRIDGE_MDCT_INVERSE_FULL, 1}
    };

    int ti;
    int li;
    const char* requested_case = NULL;
    int matched_template_count = 0;

    if (argc > 1 && argv[1] && argv[1][0] != '\0') {
        requested_case = argv[1];
    }

    if (avtx_bridge_is_stub()) {
        fprintf(stderr, "AVTX bridge is in stub mode; real bridge build is required.\n");
        return 1;
    }

    printf("META\tbackend\tavtx-bridge\n");

    for (ti = 0; ti < (int)(sizeof(templates) / sizeof(templates[0])); ++ti) {
        if (!avtx_bridge_supports_transform(templates[ti].bridge_kind)) {
            fprintf(stderr, "AVTX bridge does not support required transform kind %d (%s).\n",
                templates[ti].bridge_kind, templates[ti].name);
            return 1;
        }
    }

    for (ti = 0; ti < (int)(sizeof(templates) / sizeof(templates[0])); ++ti) {
        if (requested_case && strcmp(requested_case, templates[ti].name) != 0) {
            continue;
        }

        ++matched_template_count;
        for (li = 0; li < (int)(sizeof(lengths) / sizeof(lengths[0])); ++li) {
            case_run_t tc;
            float* input = NULL;
            float* output = NULL;

            tc.name = templates[ti].name;
            tc.bridge_kind = templates[ti].bridge_kind;
            tc.full_imdct = templates[ti].full_imdct;
            tc.logical_length = lengths[li];

            if (strcmp(tc.name, "mdct-forward") == 0) {
                tc.input_length = tc.logical_length * 2;
                tc.output_length = tc.logical_length;
            } else if (strcmp(tc.name, "imdct-half") == 0) {
                tc.input_length = tc.logical_length;
                tc.output_length = tc.logical_length;
            } else if (strcmp(tc.name, "imdct-full") == 0) {
                tc.input_length = tc.logical_length;
                tc.output_length = tc.logical_length * 2;
            } else {
                tc.input_length = tc.logical_length;
                tc.output_length = tc.logical_length;
            }

            input = (float*)malloc((size_t)tc.input_length * sizeof(float));
            output = (float*)malloc((size_t)tc.output_length * sizeof(float));
            if (!input || !output) {
                fprintf(stderr, "Out of memory while allocating %s len=%d\n",
                    tc.name, tc.logical_length);
                free(input);
                free(output);
                return 1;
            }

            fill_input(input, tc.input_length, (ti * 100) + li + 7);
            if (run_bridge_case(&tc, input, output) != 0) {
                free(input);
                free(output);
                return 1;
            }

            print_case_line(&tc, output);

            free(input);
            free(output);
        }
    }

    if (requested_case && matched_template_count == 0) {
        fprintf(stderr, "Unknown case filter: %s\n", requested_case);
        return 1;
    }

    return 0;
}
