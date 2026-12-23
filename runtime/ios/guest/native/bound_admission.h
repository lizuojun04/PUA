#ifndef DSH_IOS_BOUND_ADMISSION_H
#define DSH_IOS_BOUND_ADMISSION_H
#include "bound_file.h"
struct dsh_path_span {
  const char *bytes;
  size_t length;
};
dsh_root *dsh_admit_workspace(struct dsh_path_span requested,
                              const struct dsh_path_span *protected_paths,
                              size_t protected_count, bool readonly);
#endif
