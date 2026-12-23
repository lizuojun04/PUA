#ifndef RUNNER_UTILS_H_
#define RUNNER_UTILS_H_

#include <string>
#include <vector>

void CreateAndAttachConsole();

std::string Utf8FromUtf16(const wchar_t* utf16_string);

bool Utf16FromUtf8(const std::string& utf8_string, std::wstring* out);

std::wstring GetExecutablePath();

std::vector<std::string> GetCommandLineArguments();

#endif
