#ifndef DSH_TEMU_EMBED_RAM_H
#define DSH_TEMU_EMBED_RAM_H
#include <stddef.h>
#include <stdint.h>

typedef struct {
    uint64_t tracked_bytes, eligible_bytes, advised_bytes;
    int eligible, attempted, error_code;
} DshTemuRamRetirement;

void dsh_temu_ram_capture(void *ram, size_t bytes);
void dsh_temu_ram_allow_retirement(void);
DshTemuRamRetirement dsh_temu_ram_retire_joined(void);
#endif
