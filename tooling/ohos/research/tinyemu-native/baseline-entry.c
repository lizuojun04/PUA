#include "temu_embed.h"

_Thread_local int dsh_temu_wait_error;

int temu_embed_run_controlled_wake(const char *path, int in_fd, int out_fd,
                                  int wake_read_fd, TemuInitialized initialized,
                                  TemuShouldStop stop, void *opaque)
{
    (void)wake_read_fd;
    dsh_temu_wait_error = 0;
    return temu_embed_run_controlled(path, in_fd, out_fd, initialized, stop, opaque);
}
