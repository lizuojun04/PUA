#ifndef DSH_GUEST_BACKEND_H
#define DSH_GUEST_BACKEND_H
#include <stddef.h>
#include <stdint.h>

enum dsh_guest_state { DSH_GUEST_COLD, DSH_GUEST_READY,
                       DSH_GUEST_RUNNING, DSH_GUEST_QUARANTINED };
struct dsh_guest_options {
  const char *root;
  const char *const *protected_paths;
  size_t protected_count;
};
struct dsh_guest_request {
  const char *const *argv;
  size_t argc;
  const char *const *env;
  size_t envc;
  const char *cwd;
  const char *workspace;
  const char *temporary;
  int workspace_readonly;
};
struct dsh_guest_result {
  int exit_code;
  int abandoned;
  int resources_settled;
};
typedef int (*dsh_guest_output)(void *, int stream, uint64_t end_offset,
                              const void *, size_t);
int dsh_guest_initialize(const struct dsh_guest_options *);
int dsh_guest_begin_install_change(void);
void dsh_guest_end_install_change(void);
int dsh_guest_crash_status(const char *directory, int *suspended);
int dsh_guest_crash_resume(const char *directory);
int dsh_guest_start(const struct dsh_guest_request *, dsh_guest_output, void *,
                    uint64_t *job_id);
int dsh_guest_start_with_clock(const struct dsh_guest_request *, dsh_guest_output,
    void *, uint64_t *, double (*now_ms)(void *), void *clock_context);
int dsh_guest_start_with_permissions(const struct dsh_guest_request *,
    dsh_guest_output, void *, uint64_t *, int root_writable,
    double (*now_ms)(void *), void *clock_context);
int dsh_guest_stdin_write(uint64_t, const void *, size_t, size_t *written);
int dsh_guest_stdin_close(uint64_t);
int dsh_guest_ack(uint64_t, int stream, uint64_t end_offset);
int dsh_guest_cancel(uint64_t);
int dsh_guest_kill(uint64_t);
int dsh_guest_abandon(uint64_t);
int dsh_guest_wait(uint64_t, unsigned timeout_ms, struct dsh_guest_result *);
enum dsh_guest_state dsh_guest_status(void);
#endif
