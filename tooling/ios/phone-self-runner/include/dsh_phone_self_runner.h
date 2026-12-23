#ifndef DSH_PHONE_SELF_RUNNER_H
#define DSH_PHONE_SELF_RUNNER_H

#include <stdint.h>
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif


typedef void (*dsh_phone_xctest_callback)(const char *run_id, int32_t kind,
                                          const char *payload);

uint64_t dsh_phone_xctest_start(const char *config_json,
                               dsh_phone_xctest_callback callback);

uint64_t dsh_phone_xctest_start_bytes(const uint8_t *config_json, size_t config_len,
    const uint8_t *pairing_plist, size_t pairing_len, dsh_phone_xctest_callback callback);

void dsh_phone_xctest_stop(uint64_t handle);

typedef void (*dsh_phone_core_event_callback)(uint64_t handle,
    const char *run_id, int32_t kind, const char *event_json);
typedef void (*dsh_phone_core_result_callback)(uint64_t handle,
    uint64_t request_id, int32_t status, const char *result_json,
    const uint8_t *bytes, size_t bytes_len);

const char *dsh_phone_core_build_identity(void);

int32_t dsh_phone_core_start(const uint8_t *config_json, size_t config_len,
    dsh_phone_core_event_callback callback, uint64_t *handle_out);
int32_t dsh_phone_core_start_bytes(const uint8_t *config_json, size_t config_len,
    const uint8_t *pairing_plist, size_t pairing_len,
    dsh_phone_core_event_callback callback, uint64_t *handle_out);
int32_t dsh_phone_core_request(uint64_t handle, uint64_t request_id,
    const uint8_t *request_json, size_t request_len,
    dsh_phone_core_result_callback callback);

void dsh_phone_core_cancel(uint64_t handle, uint64_t request_id);
void dsh_phone_core_stop(uint64_t handle);

#ifdef __cplusplus
}
#endif
#endif
