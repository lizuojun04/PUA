#ifndef DSH_GUEST_DNS_H
#define DSH_GUEST_DNS_H
#include <stddef.h>
int dsh_dns_format(const char *const *servers, size_t count, char *out, size_t capacity);
int dsh_dns_sync(void);
#endif
