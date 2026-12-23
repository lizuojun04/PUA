#pragma once
#include <stdint.h>
struct DshPhoneInputV1 {
  uint32_t size, version, operation, reserved;
  uint64_t generation;
  int64_t deadline_ms;
  char engine_id[129], request_id[65], nonce[65], tool[65];
  const char* data;
  uint32_t data_size;
};
struct DshPhoneSnapshotV1 {
  uint32_t size, version, available, foreground;
  uint64_t generation;
  int64_t now_ms;
  char engine_id[129], owner_hash[65];
};
enum DshPhoneOperationV1 : uint32_t { DshPhoneBind = 1, DshPhoneSnapshot = 2,
  DshPhoneClaim = 3, DshPhoneRevoke = 4, DshPhoneComplete = 5 };
using DshHostPhoneV1 = int (*)(const DshPhoneInputV1*, DshPhoneSnapshotV1*) noexcept;
