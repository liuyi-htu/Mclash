#include "flutter_window.h"

#include <array>
#include <cstddef>
#include <cstdint>
#include <optional>

#include <dwmapi.h>
#include <dwrite.h>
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

std::optional<bool> HasChineseInterfaceFont() {
  winrt::com_ptr<IDWriteFactory> factory;
  if (FAILED(DWriteCreateFactory(
          DWRITE_FACTORY_TYPE_SHARED, __uuidof(IDWriteFactory),
          reinterpret_cast<IUnknown**>(factory.put())))) {
    return std::nullopt;
  }

  winrt::com_ptr<IDWriteFontCollection> fonts;
  if (FAILED(factory->GetSystemFontCollection(fonts.put(), TRUE))) {
    return std::nullopt;
  }

  // Sample simplified Chinese characters from the interface. Different
  // characters may be supplied by different system fallback font families.
  constexpr std::array<UINT32, 10> characters = {
      0x7B80, 0x4F53, 0x4E2D, 0x6587, 0x7F51,
      0x7EDC, 0x8BBE, 0x7F6E, 0x89C4, 0x5219};
  std::array<bool, characters.size()> present{};
  std::size_t remaining = characters.size();
  for (UINT32 index = 0; index < fonts->GetFontFamilyCount(); ++index) {
    winrt::com_ptr<IDWriteFontFamily> family;
    winrt::com_ptr<IDWriteFont> font;
    if (FAILED(fonts->GetFontFamily(index, family.put())) ||
        FAILED(family->GetFirstMatchingFont(
            DWRITE_FONT_WEIGHT_NORMAL, DWRITE_FONT_STRETCH_NORMAL,
            DWRITE_FONT_STYLE_NORMAL, font.put()))) {
      continue;
    }
    for (std::size_t i = 0; i < characters.size(); ++i) {
      if (present[i]) continue;
      BOOL found = FALSE;
      if (SUCCEEDED(font->HasCharacter(characters[i], &found)) && found) {
        present[i] = true;
        if (--remaining == 0) return true;
      }
    }
  }
  return false;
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
    if (call.method_name() == "hasChineseInterfaceFont") {
      const auto available = HasChineseInterfaceFont();
      if (available.has_value()) {
        result->Success(flutter::EncodableValue(*available));
      } else {
        result->Success();
      }
      return;
    }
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
  if (message == WM_FONTCHANGE && flutter_controller_) {
    flutter_controller_->engine()->ReloadSystemFonts();
    if (appearance_channel_) {
      appearance_channel_->InvokeMethod("systemFontsChanged", nullptr);
    }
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

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
