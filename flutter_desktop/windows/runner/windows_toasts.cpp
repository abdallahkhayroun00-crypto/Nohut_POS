#include "windows_toasts.h"

#include <flutter/standard_method_codec.h>
#include <shellapi.h>

#include <winrt/Windows.Data.Xml.Dom.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.UI.Notifications.h>

#include <variant>

namespace {

constexpr wchar_t kAppId[] = L"NohutFalafel.POS";
constexpr wchar_t kAppKey[] =
    L"Software\\Classes\\AppUserModelId\\NohutFalafel.POS";
constexpr UINT kToastClicked = WM_APP + 0x4E;
constexpr size_t kKept = 40;

namespace notifications = winrt::Windows::UI::Notifications;

void SetValue(const wchar_t* name, const std::wstring& value) {
  ::RegSetKeyValueW(HKEY_CURRENT_USER, kAppKey, name, REG_SZ, value.c_str(),
                    static_cast<DWORD>((value.size() + 1) * sizeof(wchar_t)));
}

std::wstring AssetPath(const wchar_t* name) {
  wchar_t buffer[MAX_PATH] = {};
  const DWORD size = ::GetModuleFileNameW(nullptr, buffer, MAX_PATH);
  if (size == 0 || size >= MAX_PATH) return L"";
  std::wstring path(buffer, size);
  return path.substr(0, path.find_last_of(L'\\') + 1) +
         L"data\\flutter_assets\\assets\\brand\\" + name;
}

std::string Argument(const flutter::EncodableMap* map, const char* key) {
  if (!map) return "";
  const auto it = map->find(flutter::EncodableValue(key));
  if (it == map->end()) return "";
  const auto* text = std::get_if<std::string>(&it->second);
  return text ? *text : "";
}

}  // namespace

// Clicks arrive only while the notification object is alive.
struct WindowsToasts::Shown {
  explicit Shown(notifications::ToastNotification value)
      : toast(std::move(value)) {}
  notifications::ToastNotification toast;
  winrt::event_token activated{};
};

WindowsToasts::WindowsToasts(flutter::BinaryMessenger* messenger, HWND window)
    : window_(window) {
  channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger, "nohut/windows_toasts",
      &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        const auto* map = std::get_if<flutter::EncodableMap>(call.arguments());
        if (call.method_name() == "show") {
          result->Success(flutter::EncodableValue(
              Show(Argument(map, "xml"), Argument(map, "tag"))));
        } else if (call.method_name() == "status") {
          result->Success(flutter::EncodableValue(Status()));
        } else if (call.method_name() == "openSettings") {
          ::ShellExecuteW(nullptr, L"open", L"ms-settings:notifications",
                          nullptr, nullptr, SW_SHOWNORMAL);
          result->Success();
        } else {
          result->NotImplemented();
        }
      });
}

WindowsToasts::~WindowsToasts() {
  if (channel_) channel_->SetMethodCallHandler(nullptr);
  for (auto& item : shown_) {
    try {
      item->toast.Activated(item->activated);
    } catch (const winrt::hresult_error&) {
    }
  }
}

void WindowsToasts::Register() {
  if (registered_) return;
  SetValue(L"DisplayName", L"Nohut Falafel POS");
  const std::wstring icon = AssetPath(L"bildirim-logo.png");
  if (!icon.empty()) SetValue(L"IconUri", icon);
  SetValue(L"IconBackgroundColor", L"FF123B2D");
  registered_ = true;
}

std::string WindowsToasts::Show(const std::string& xml,
                                const std::string& tag) {
  try {
    Register();
    winrt::Windows::Data::Xml::Dom::XmlDocument document;
    document.LoadXml(winrt::to_hstring(xml));
    auto item = std::make_unique<Shown>(
        notifications::ToastNotification(document));
    if (!tag.empty()) item->toast.Tag(winrt::to_hstring(tag));
    const HWND window = window_;
    // Raised on a worker thread: hand the click to the window's own thread.
    item->activated = item->toast.Activated(
        [window](const notifications::ToastNotification&,
                 const winrt::Windows::Foundation::IInspectable& args) {
          std::string arguments;
          if (const auto activated =
                  args.try_as<notifications::ToastActivatedEventArgs>()) {
            arguments = winrt::to_string(activated.Arguments());
          }
          auto* payload = new std::string(arguments);
          if (!::PostMessageW(window, kToastClicked, 0,
                              reinterpret_cast<LPARAM>(payload))) {
            delete payload;
          }
        });
    notifications::ToastNotificationManager::CreateToastNotifier(kAppId).Show(
        item->toast);
    shown_.push_back(std::move(item));
    if (shown_.size() > kKept) shown_.pop_front();
    return "ok";
  } catch (const winrt::hresult_error& error) {
    return "error:" + winrt::to_string(error.message());
  }
}

std::string WindowsToasts::Status() {
  try {
    Register();
    const auto setting =
        notifications::ToastNotificationManager::CreateToastNotifier(kAppId)
            .Setting();
    switch (setting) {
      case notifications::NotificationSetting::Enabled:
        return "enabled";
      case notifications::NotificationSetting::DisabledForApplication:
        return "app";
      case notifications::NotificationSetting::DisabledForUser:
        return "user";
      default:
        return "policy";
    }
  } catch (const winrt::hresult_error&) {
    // Windows knows the app only after its first notification.
    return "unknown";
  }
}

bool WindowsToasts::HandleMessage(UINT message, LPARAM lparam) {
  if (message != kToastClicked) return false;
  const std::unique_ptr<std::string> payload(
      reinterpret_cast<std::string*>(lparam));
  if (::IsIconic(window_)) ::ShowWindow(window_, SW_RESTORE);
  ::SetForegroundWindow(window_);
  if (payload && channel_) {
    channel_->InvokeMethod("opened",
                           std::make_unique<flutter::EncodableValue>(*payload));
  }
  return true;
}
