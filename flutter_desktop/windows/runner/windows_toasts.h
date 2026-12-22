#ifndef RUNNER_WINDOWS_TOASTS_H_
#define RUNNER_WINDOWS_TOASTS_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>

#include <deque>
#include <memory>
#include <string>

// Windows notifications (Action Center) for the POS. Dart builds the toast
// XML; this class only registers the app name and logo for the signed-in
// user, shows the toast and reports a click back.
class WindowsToasts {
 public:
  WindowsToasts(flutter::BinaryMessenger* messenger, HWND window);
  ~WindowsToasts();
  WindowsToasts(const WindowsToasts&) = delete;
  WindowsToasts& operator=(const WindowsToasts&) = delete;

  // True when the message was a toast click posted by this class.
  bool HandleMessage(UINT message, LPARAM lparam);

 private:
  struct Shown;
  std::string Show(const std::string& xml, const std::string& tag);
  std::string Status();
  void Register();

  HWND window_;
  bool registered_ = false;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
  std::deque<std::unique_ptr<Shown>> shown_;
};

#endif  // RUNNER_WINDOWS_TOASTS_H_
