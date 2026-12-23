#ifndef RUNNER_FIREWALL_ELEVATION_H_
#define RUNNER_FIREWALL_ELEVATION_H_

#include <windows.h>

#include <optional>
#include <string>
#include <vector>

namespace firewall {

inline constexpr wchar_t kRuleName[] = L"PUA \u4E3B\u673A";
inline constexpr wchar_t kHelperFlag[] = L"--dsh-allow-firewall";

inline constexpr int kHelperExitOk = 0;
inline constexpr int kHelperExitInvalidArgs = 2;
inline constexpr int kHelperExitNotFound = 3;
inline constexpr int kHelperExitSpawnFailed = 4;
inline constexpr int kHelperExitNetshFailed = 5;

struct PathValidation {
  bool ok = false;
  std::wstring normalized;
  std::string error_code;
  std::string error_message;
};

enum class ElevationStatus {
  kAllowed,
  kCancelled,
  kInvalidProgram,
  kNotFound,
  kFailed,
  kTimeout,
};

struct ElevationResult {
  ElevationStatus status = ElevationStatus::kFailed;
  std::string code;
  std::string message;
};

PathValidation ValidateNodeProgramPath(const std::wstring& raw_path);

std::wstring DefaultBundledNodePath(const std::wstring& exe_path);

std::wstring QuoteWin32Arg(const std::wstring& arg);

std::wstring BuildHelperParameters(const std::wstring& normalized_program);

std::vector<std::wstring> BuildNetshCommandLines(
    const std::wstring& netsh_exe,
    const std::wstring& normalized_program);

bool IsRegularFile(const std::wstring& path);

std::optional<int> MaybeRunHelper();

ElevationResult LaunchElevatedUpdate(HWND parent_hwnd,
                                     const std::wstring& exe_path,
                                     const std::wstring& normalized_program);

}

#endif
