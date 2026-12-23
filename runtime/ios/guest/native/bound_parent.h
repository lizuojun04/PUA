#ifndef DSH_IOS_BOUND_PARENT_H
#define DSH_IOS_BOUND_PARENT_H
#include <stddef.h>
int dsh_bound_parent(int root_fd, const char *path, size_t length,
                     int *parent_fd, char *leaf, size_t leaf_capacity);
#endif
