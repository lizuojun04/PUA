#ifndef DSH_IOS_JOB_THREADS_H
#define DSH_IOS_JOB_THREADS_H
#include <pthread.h>
#include <stddef.h>
#include <stdint.h>
typedef struct dsh_job_threads dsh_job_threads;
enum dsh_thread_state {
  DSH_THREADS_READY,
  DSH_THREADS_RUNNING,
  DSH_THREADS_FAULT,
  DSH_THREADS_STOPPED
};
dsh_job_threads *dsh_job_threads_new(void);
int dsh_job_threads_begin(dsh_job_threads *, uint64_t id);
int dsh_job_threads_spawn(dsh_job_threads *, uint64_t id, pthread_t *,
                          void *(*entry)(void *), void *argument);
int dsh_job_threads_seal(dsh_job_threads *, uint64_t id);
int dsh_job_threads_wait(dsh_job_threads *, uint64_t id, unsigned timeout_ms);
void dsh_job_threads_status(dsh_job_threads *, enum dsh_thread_state *,
                            size_t *pending);
int dsh_job_threads_fault(dsh_job_threads *, uint64_t id);
int dsh_job_threads_destroy(dsh_job_threads *);
int dsh_job_threads_install(dsh_job_threads *);
int dsh_guest_task_start(uint64_t id, pthread_t *, void *(*entry)(void *),
                         void *argument);
#endif
