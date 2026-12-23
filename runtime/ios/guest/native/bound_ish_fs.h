#ifndef DSH_IOS_BOUND_ISH_FS_H
#define DSH_IOS_BOUND_ISH_FS_H
#include "bound_file.h"
#include "kernel/fs.h"
int dsh_bound_mount(const char *point, dsh_root *root, uid_t_ uid, uid_t_ gid);
#endif
