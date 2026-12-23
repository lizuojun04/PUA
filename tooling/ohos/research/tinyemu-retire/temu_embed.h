#ifndef TEMU_EMBED_H
#define TEMU_EMBED_H

typedef void (*TemuInitialized)(void *opaque);
typedef int (*TemuShouldStop)(void *opaque);
enum {
    TEMU_EMBED_RETRYABLE_START_FAILURE = -1,
    TEMU_EMBED_UNRECOVERED_START_FAILURE = -2,
    TEMU_EMBED_STOPPED_UNRELEASED = -3,
    TEMU_EMBED_CANCELLED_UNRELEASED = -4,
    TEMU_EMBED_OUTPUT_UNRELEASED = -5,
    TEMU_EMBED_OWNER_UNRELEASED = -6,
    TEMU_EMBED_INPUT_UNRELEASED = -7,
    TEMU_EMBED_RETIRE_FAILED_UNRELEASED = -8
};

int temu_embed_run_initialized(const char *path, int in_fd, int out_fd,
                               TemuInitialized initialized, void *opaque);
int temu_embed_run(const char *path, int in_fd, int out_fd);

int temu_embed_run_controlled(const char *path, int in_fd, int out_fd,
                             TemuInitialized initialized, TemuShouldStop stop,
                             void *opaque);
#endif
