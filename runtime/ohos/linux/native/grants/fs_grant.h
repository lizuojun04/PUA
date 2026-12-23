#ifndef DSH_FS_GRANT_H
#define DSH_FS_GRANT_H
struct FSDevice;
struct FSDevice *fs_grant_init(const char *ticket);
int fs_grant_request_begin(struct FSDevice *,unsigned);
void fs_grant_request_end(struct FSDevice *);
int fs_grant_retire(struct FSDevice *);
int fs_grant_destroy(struct FSDevice *);
#endif
