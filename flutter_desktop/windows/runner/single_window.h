#ifndef RUNNER_SINGLE_WINDOW_H_
#define RUNNER_SINGLE_WINDOW_H_

#include <windows.h>

#include <cwctype>
#include <functional>
#include <string>
#include <vector>

// One window per installation and mode. The POS can open with Windows, so a
// later double click must show that window instead of starting a second POS
// on the same database.
class SingleWindow {
 public:
  explicit SingleWindow(const std::vector<std::string>& arguments) {
    wchar_t buffer[MAX_PATH] = {};
    const DWORD size = ::GetModuleFileNameW(nullptr, buffer, MAX_PATH);
    std::wstring id(buffer, size);
    for (auto& c : id) c = static_cast<wchar_t>(std::towlower(c));
    for (const auto& argument : arguments) {
      if (argument.rfind("--remote", 0) == 0) id += L"|remote";
      if (argument == "--secondary") id += L"|secondary";
    }
    key_ = L"NohutFalafel." + std::to_wstring(std::hash<std::wstring>{}(id));
    mutex_ = ::CreateMutexW(nullptr, FALSE, (L"Local\\" + key_).c_str());
  }

  ~SingleWindow() {
    if (!mutex_) return;
    if (owned_) ::ReleaseMutex(mutex_);
    ::CloseHandle(mutex_);
  }

  SingleWindow(const SingleWindow&) = delete;
  SingleWindow& operator=(const SingleWindow&) = delete;

  // True when another POS is open; its window was brought to the front. A
  // POS that is just closing gets ten seconds to finish.
  bool ShowExisting() {
    if (!mutex_) return false;
    for (int i = 0; i < 40; ++i) {
      const DWORD wait = ::WaitForSingleObject(mutex_, i == 0 ? 0 : 250);
      if (wait == WAIT_OBJECT_0 || wait == WAIT_ABANDONED) {
        owned_ = true;
        return false;
      }
      HWND window = nullptr;
      while ((window = ::FindWindowExW(nullptr, window,
                                       L"FLUTTER_RUNNER_WIN32_WINDOW",
                                       nullptr)) != nullptr) {
        if (!::GetPropW(window, key_.c_str())) continue;
        if (::IsIconic(window)) ::ShowWindow(window, SW_RESTORE);
        ::SetForegroundWindow(window);
        return true;
      }
    }
    return false;
  }

  void Mark(HWND window) {
    ::SetPropW(window, key_.c_str(), reinterpret_cast<HANDLE>(1));
  }

 private:
  std::wstring key_;
  HANDLE mutex_ = nullptr;
  bool owned_ = false;
};

#endif  // RUNNER_SINGLE_WINDOW_H_
