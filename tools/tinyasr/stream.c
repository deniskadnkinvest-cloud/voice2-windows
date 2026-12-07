/* SPDX-License-Identifier: GPL-3.0-or-later */
/* A separate TinyASR worker. Input: mono 16 kHz float32 PCM, little-endian.
 * Output: one JSON event array per line. The app consumes committed words.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "tinyasr.h"

static unsigned char *read_model(const char *path, size_t *size) {
    FILE *file = fopen(path, "rb");
    if (!file) {
        perror(path);
        return NULL;
    }
    long length = -1;
    if (fseek(file, 0, SEEK_END) == 0) {
        length = ftell(file);
    }
    unsigned char *bytes = NULL;
    if (length > 0 && fseek(file, 0, SEEK_SET) == 0) {
        bytes = malloc((size_t)length);
        if (bytes && fread(bytes, 1, (size_t)length, file) == (size_t)length) {
            *size = (size_t)length;
            fclose(file);
            return bytes;
        }
    }
    fprintf(stderr, "Cannot read model: %s\n", path);
    free(bytes);
    fclose(file);
    return NULL;
}

static int send_events(const char *events, int include_partial) {
    if (!events) {
        return -1;
    }
    if (include_partial || strstr(events, "\"type\":\"commit\"") ||
        strstr(events, "\"type\":\"replace\"")) {
        return puts(events) == EOF ? -1 : fflush(stdout);
    }
    return 0;
}

int main(int argc, char **argv) {
    if (argc != 3 && (argc != 4 || strcmp(argv[3], "--events") != 0)) {
        fprintf(stderr, "Usage: tinyasr-stream ASR.tzf VAD.onnx [--events]\n");
        return 2;
    }

    size_t asr_size = 0, vad_size = 0;
    unsigned char *asr = read_model(argv[1], &asr_size);
    unsigned char *vad = read_model(argv[2], &vad_size);
    char error[512] = "Missing model";
    tinyasr_models *models = asr && vad
        ? tinyasr_load(asr, asr_size, vad, vad_size, error, sizeof(error))
        : NULL;
    free(asr);
    free(vad);
    if (!models) {
        fprintf(stderr, "TinyASR model: %s\n", error);
        return 1;
    }

    tinyasr_session *session = tinyasr_session_new(models, "ru", "ru", NULL, 0, 0);
    int status = 1;
    if (session) {
        float samples[1600];
        size_t count;
        while ((count = fread(samples, 1, sizeof(samples), stdin)) != 0) {
            if (count % sizeof(float) != 0 ||
                send_events(tinyasr_session_push(session, samples, count / sizeof(float)), argc == 4) != 0) {
                goto done;
            }
        }
        if (!ferror(stdin) && send_events(tinyasr_session_finish(session), argc == 4) == 0) {
            status = 0;
        }
    }
done:
    tinyasr_session_free(session);
    tinyasr_free(models);
    return status;
}
