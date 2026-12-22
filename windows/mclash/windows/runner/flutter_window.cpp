#include "flutter_window.h"

#include <cstdint>
#include <optional>

#include <dwmapi.h>
#include <winrt/Windows.UI.ViewManagement.h>

#include "flutter/generated_plugin_registrant.h"

namespace {
std::optional<int64_t> GetSystemAccentColor() {
  try {
    using namespace winrt::Windows::UI::ViewManagement;
    const auto color = UISettings().GetColorValue(UIColorType::Accent);
    return 0xFF000000LL | (static_cast<int64_t>(color.R) << 16) |
           (static_cast<int64_t>(color.G) << 8) | color.B;
  } catch (const winrt::hresult_error&) {
    DWORD color = 0;
    BOOL opaque = FALSE;
    if (SUCCEEDED(DwmGetColorizationColor(&color, &opaque))) {
      return 0xFF000000LL | (color & 0x00FFFFFF);
    }
    return std::nullopt;
  }
}
}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  appearance_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "mclash/appearance",
          &flutter::StandardMethodCodec::GetInstance());
  appearance_channel_->SetMethodCallHandler([](const auto& call, auto result) {
    if (call.method_name() != "getSystemAccentColor") {
      result->NotImplemented();
      return;
    }
    const auto color = GetSystemAccentColor();
    if (color) {
      result->Success(flutter::EncodableValue(*color));
    } else {
      result->Success();
    }
  });
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  if (appearance_channel_) {
    appearance_channel_->SetMethodCallHandler(nullptr);
    appearance_channel_.reset();
  }
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (appearance_channel_ &&
      (message == WM_DWMCOLORIZATIONCOLORCHANGED ||
       message == WM_SETTINGCHANGE)) {
    appearance_channel_->InvokeMethod("systemAccentChanged", nullptr);
  }
  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
