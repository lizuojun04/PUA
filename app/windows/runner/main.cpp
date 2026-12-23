#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include <functional>
#include <string>

#include "firewall_elevation.h"
#include "flutter_window.h"
#include "utils.h"

namespace {

std::wstring ReadEnvVar(const wchar_t* name) {
  DWORD required = ::GetEnvironmentVariableW(name, nullptr, 0);
  if (required == 0) {
    return std::wstring();
  }
  std::wstring value(required, L'\0');
  DWORD written = ::GetEnvironmentVariableW(name, value.data(), required);
  if (written == 0 || written >= required) {
    return std::wstring();
  }
  value.resize(written);
  return value;
}

HANDLE AcquireSingleInstance() {
  std::wstring appdata = ReadEnvVar(L"APPDATA");
  std::wstring name =
      L"Local\\DshGoDesktop-" + std::to_wstring(std::hash<std::wstring>{}(appdata));
  HANDLE mutex = ::CreateMutexW(nullptr, TRUE, name.c_str());
  if (mutex != nullptr && ::GetLastError() == ERROR_ALREADY_EXISTS) {
    ::CloseHandle(mutex);
    return nullptr;
  }
  return mutex;
}

void BringFirstWindowForward() {
  HWND window = ::FindWindowW(L"FLUTTER_RUNNER_WIN32_WINDOW", L"PUA");
  if (window == nullptr) return;
  ::ShowWindow(window, ::IsIconic(window) ? SW_RESTORE : SW_SHOW);
  ::SetForegroundWindow(window);
}

}

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  if (std::optional<int> exit_code = firewall::MaybeRunHelper()) {
    return *exit_code;
  }

  HANDLE instance_mutex = AcquireSingleInstance();
  if (instance_mutex == nullptr) {
    BringFirstWindowForward();
    return EXIT_SUCCESS;
  }

  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  project.set_impeller_switch(flutter::ImpellerSwitch::Disabled);

  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 720);
  if (!window.Create(L"PUA", origin, size)) {
    ::CoUninitialize();
    ::CloseHandle(instance_mutex);
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  ::CloseHandle(instance_mutex);
  return EXIT_SUCCESS;
}
