#include <locale.h>
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <windows.h>

#include "avtx_bridge.h"

typedef struct transform_case_t {
    const char* name;
    int kind;
    int full_imdct;
} transform_case_t;

static volatile double g_sink = 0.0;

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

static int input_length_for(const transform_case_t* tc, int logical_length)
{
    if (tc->kind == AVTX_BRIDGE_MDCT_FORWARD) {
        return logical_length * 2;
    }
    return logical_length;
}

static int output_length_for(const transform_case_t* tc, int logical_length)
{
    if (tc->kind == AVTX_BRIDGE_MDCT_INVERSE_FULL) {
        return logical_length * 2;
    }
    return logical_length;
}

static int call_execute(const transform_case_t* tc, int logical_length,
    const float* input, float* output)
{
    uint64_t flags = AVTX_BRIDGE_FLAG_NONE;
    if (tc->full_imdct) {
        flags |= AVTX_BRIDGE_FLAG_FULL_IMDCT;
    }

    return avtx_bridge_execute_f32(
        tc->kind,
        flags,
        input,
        sizeof(float),
        logical_length,
        output,
        sizeof(float));
}

static int call_direct(const transform_case_t* tc, int logical_length,
    const float* input, float* output)
{
    switch (tc->kind) {
    case AVTX_BRIDGE_DCT_FORWARD:
        return avtx_bridge_dct_forward_f32(input, logical_length, output);
    case AVTX_BRIDGE_DCT_INVERSE:
        return avtx_bridge_dct_inverse_f32(input, logical_length, output);
    case AVTX_BRIDGE_DST_FORWARD:
        return avtx_bridge_dst_forward_f32(input, logical_length, output);
    case AVTX_BRIDGE_DST_INVERSE:
        return avtx_bridge_dst_inverse_f32(input, logical_length, output);
    case AVTX_BRIDGE_MDCT_FORWARD:
        return avtx_bridge_mdct_forward_f32(input, logical_length, output);
    case AVTX_BRIDGE_MDCT_INVERSE:
        return avtx_bridge_mdct_inverse_f32(input, logical_length, output);
    case AVTX_BRIDGE_MDCT_INVERSE_FULL:
        return avtx_bridge_mdct_inverse_full_f32(input, logical_length, output);
    default:
        return -1;
    }
}

static double now_ns(void)
{
    static LARGE_INTEGER freq;
    static int initialized = 0;
    LARGE_INTEGER counter;

    if (!initialized) {
        QueryPerformanceFrequency(&freq);
        initialized = 1;
    }

    QueryPerformanceCounter(&counter);
    return (double)counter.QuadPart * (1000000000.0 / (double)freq.QuadPart);
}

static int run_iterations(const transform_case_t* tc, int logical_length,
    const float* input, float* output, int output_length,
    int iterations, int use_execute,
    double* elapsed_ns, double* checksum)
{
    int iter;
    double start_ns;
    double end_ns;
    double local_sum = 0.0;

    start_ns = now_ns();
    for (iter = 0; iter < iterations; ++iter) {
        int status;
        int probe_index;

        if (use_execute) {
            status = call_execute(tc, logical_length, input, output);
        } else {
            status = call_direct(tc, logical_length, input, output);
        }
        if (status != 0) {
            return status;
        }

        probe_index = (iter * 17 + logical_length) % output_length;
        local_sum += output[probe_index];
    }
    end_ns = now_ns();

    *elapsed_ns = end_ns - start_ns;
    *checksum = local_sum;
    g_sink += local_sum;
    return 0;
}

static int parse_lengths(const char* text, int* out_lengths, int max_count)
{
    char* copy;
    char* token;
    int count = 0;

    if (!text || !text[0]) {
        return -1;
    }

    copy = _strdup(text);
    if (!copy) {
        return -1;
    }

    token = strtok(copy, ",");
    while (token && count < max_count) {
        int length = atoi(token);
        if (length <= 0) {
            free(copy);
            return -1;
        }
        out_lengths[count++] = length;
        token = strtok(NULL, ",");
    }

    free(copy);
    return count;
}

int main(int argc, char** argv)
{
    static const transform_case_t cases[] = {
        {"dct-forward", AVTX_BRIDGE_DCT_FORWARD, 0},
        {"dst-forward", AVTX_BRIDGE_DST_FORWARD, 0},
        {"dst-inverse", AVTX_BRIDGE_DST_INVERSE, 0},
        {"mdct-forward", AVTX_BRIDGE_MDCT_FORWARD, 0},
        {"imdct-half", AVTX_BRIDGE_MDCT_INVERSE, 0},
        {"imdct-full", AVTX_BRIDGE_MDCT_INVERSE_FULL, 1}
    };
    int lengths[32] = {16, 32, 64, 128, 256, 512, 1024, 2048};
    int length_count = 8;
    int target_ms = 60;
    int include_execute = 1;
    int include_direct = 1;
    int argi;

    setlocale(LC_NUMERIC, "C");

    for (argi = 1; argi < argc; ++argi) {
        if (strcmp(argv[argi], "--target-ms") == 0 && (argi + 1) < argc) {
            target_ms = atoi(argv[++argi]);
            if (target_ms <= 0) {
                fprintf(stderr, "Invalid --target-ms value.\n");
                return 1;
            }
        } else if (strcmp(argv[argi], "--lengths") == 0 && (argi + 1) < argc) {
            length_count = parse_lengths(argv[++argi], lengths, (int)(sizeof(lengths) / sizeof(lengths[0])));
            if (length_count <= 0) {
                fprintf(stderr, "Invalid --lengths value.\n");
                return 1;
            }
        } else if (strcmp(argv[argi], "--api") == 0 && (argi + 1) < argc) {
            const char* api_value = argv[++argi];
            if (strcmp(api_value, "execute") == 0) {
                include_execute = 1;
                include_direct = 0;
            } else if (strcmp(api_value, "direct") == 0) {
                include_execute = 0;
                include_direct = 1;
            } else if (strcmp(api_value, "both") == 0) {
                include_execute = 1;
                include_direct = 1;
            } else {
                fprintf(stderr, "Invalid --api value. Use execute|direct|both.\n");
                return 1;
            }
        } else {
            fprintf(stderr, "Unknown argument: %s\n", argv[argi]);
            return 1;
        }
    }

    if (avtx_bridge_is_stub()) {
        fprintf(stderr, "AVTX bridge is in stub mode; real bridge build is required.\n");
        return 1;
    }

    printf("META\tbackend\tavtx-bridge-bench\n");
    printf("META\tbridge_version\t%s\n", avtx_bridge_version());
    printf("META\tapi_level\t%d\n", avtx_bridge_api_level());
    printf("META\ttarget_ms\t%d\n", target_ms);
    printf("META\tcolumns\tBENCH\\tapi\\tcase\\tlen\\tin\\tout\\titers\\trounds\\tbest_ns\\tns_per_call\\tns_per_sample\\tns_per_n2\\tns_per_nlog2n\\tchecksum\n");

    for (int case_index = 0; case_index < (int)(sizeof(cases) / sizeof(cases[0])); ++case_index) {
        const transform_case_t* tc = &cases[case_index];

        if (!avtx_bridge_supports_transform(tc->kind)) {
            fprintf(stderr, "Transform not supported by bridge: %s\n", tc->name);
            return 1;
        }

        for (int len_index = 0; len_index < length_count; ++len_index) {
            int logical_length = lengths[len_index];
            int input_length = input_length_for(tc, logical_length);
            int output_length = output_length_for(tc, logical_length);
            float* input = NULL;
            float* output = NULL;
            const int rounds = 3;
            int iterations = 1;
            double target_ns = (double)target_ms * 1000000.0;

            input = (float*)malloc((size_t)input_length * sizeof(float));
            output = (float*)malloc((size_t)output_length * sizeof(float));
            if (!input || !output) {
                fprintf(stderr, "Out of memory in benchmark case=%s len=%d\n", tc->name, logical_length);
                free(input);
                free(output);
                return 1;
            }

            fill_input(input, input_length, 1000 + (case_index * 10) + len_index);

            for (int warmup = 0; warmup < 4; ++warmup) {
                if (call_direct(tc, logical_length, input, output) != 0) {
                    fprintf(stderr, "Warmup direct call failed for %s len=%d\n", tc->name, logical_length);
                    free(input);
                    free(output);
                    return 1;
                }
                if (call_execute(tc, logical_length, input, output) != 0) {
                    fprintf(stderr, "Warmup execute call failed for %s len=%d\n", tc->name, logical_length);
                    free(input);
                    free(output);
                    return 1;
                }
            }

            if (include_direct) {
                double probe_elapsed = 0.0;
                double probe_checksum = 0.0;
                double best_elapsed = 0.0;
                double best_checksum = 0.0;
                int status;

                do {
                    status = run_iterations(tc, logical_length, input, output,
                        output_length, iterations, 0,
                        &probe_elapsed, &probe_checksum);
                    if (status != 0) {
                        fprintf(stderr, "Direct benchmark failed for %s len=%d\n", tc->name, logical_length);
                        free(input);
                        free(output);
                        return 1;
                    }
                    if (probe_elapsed < target_ns && iterations < (1 << 26)) {
                        iterations *= 2;
                    } else {
                        break;
                    }
                } while (1);

                for (int round = 0; round < rounds; ++round) {
                    double elapsed = 0.0;
                    double checksum = 0.0;
                    status = run_iterations(tc, logical_length, input, output,
                        output_length, iterations, 0,
                        &elapsed, &checksum);
                    if (status != 0) {
                        fprintf(stderr, "Direct benchmark round failed for %s len=%d\n", tc->name, logical_length);
                        free(input);
                        free(output);
                        return 1;
                    }

                    if (round == 0 || elapsed < best_elapsed) {
                        best_elapsed = elapsed;
                        best_checksum = checksum;
                    }
                }

                {
                    double ns_per_call = best_elapsed / (double)iterations;
                    double n = (double)logical_length;
                    double ns_per_sample = ns_per_call / n;
                    double ns_per_n2 = ns_per_call / (n * n);
                    double ns_per_nlog2n = ns_per_call / (n * log2(n));
                    printf("BENCH\tdirect\t%s\t%d\t%d\t%d\t%d\t%d\t%.3f\t%.6f\t%.6f\t%.12f\t%.12f\t%.9f\n",
                        tc->name,
                        logical_length,
                        input_length,
                        output_length,
                        iterations,
                        rounds,
                        best_elapsed,
                        ns_per_call,
                        ns_per_sample,
                        ns_per_n2,
                        ns_per_nlog2n,
                        best_checksum);
                }
            }

            if (include_execute) {
                int execute_iterations = 1;
                double probe_elapsed = 0.0;
                double probe_checksum = 0.0;
                double best_elapsed = 0.0;
                double best_checksum = 0.0;
                int status;

                do {
                    status = run_iterations(tc, logical_length, input, output,
                        output_length, execute_iterations, 1,
                        &probe_elapsed, &probe_checksum);
                    if (status != 0) {
                        fprintf(stderr, "Execute benchmark failed for %s len=%d\n", tc->name, logical_length);
                        free(input);
                        free(output);
                        return 1;
                    }
                    if (probe_elapsed < target_ns && execute_iterations < (1 << 26)) {
                        execute_iterations *= 2;
                    } else {
                        break;
                    }
                } while (1);

                for (int round = 0; round < rounds; ++round) {
                    double elapsed = 0.0;
                    double checksum = 0.0;
                    status = run_iterations(tc, logical_length, input, output,
                        output_length, execute_iterations, 1,
                        &elapsed, &checksum);
                    if (status != 0) {
                        fprintf(stderr, "Execute benchmark round failed for %s len=%d\n", tc->name, logical_length);
                        free(input);
                        free(output);
                        return 1;
                    }

                    if (round == 0 || elapsed < best_elapsed) {
                        best_elapsed = elapsed;
                        best_checksum = checksum;
                    }
                }

                {
                    double ns_per_call = best_elapsed / (double)execute_iterations;
                    double n = (double)logical_length;
                    double ns_per_sample = ns_per_call / n;
                    double ns_per_n2 = ns_per_call / (n * n);
                    double ns_per_nlog2n = ns_per_call / (n * log2(n));
                    printf("BENCH\texecute\t%s\t%d\t%d\t%d\t%d\t%d\t%.3f\t%.6f\t%.6f\t%.12f\t%.12f\t%.9f\n",
                        tc->name,
                        logical_length,
                        input_length,
                        output_length,
                        execute_iterations,
                        rounds,
                        best_elapsed,
                        ns_per_call,
                        ns_per_sample,
                        ns_per_n2,
                        ns_per_nlog2n,
                        best_checksum);
                }
            }

            free(input);
            free(output);
        }
    }

    if (g_sink == 0.123456789) {
        printf("SINK_GUARD\t%.9f\n", g_sink);
    }

    return 0;
}
