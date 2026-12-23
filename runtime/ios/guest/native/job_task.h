#ifndef DSH_JOB_TASK_H
#define DSH_JOB_TASK_H
#include <stdint.h>
struct task;
struct dsh_job_stdio;
int dsh_job_install_stdio(struct task *, struct dsh_job_stdio *);
int dsh_job_signal(uint64_t id, int signal);
int dsh_job_reap(struct task *supervisor, uint64_t id);
#endif
