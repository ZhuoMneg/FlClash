#include "flutter_window.h"

#include <WebView2.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <shlobj.h>
#include <wrl.h>

#include <filesystem>
#include <optional>
#include <string_view>

#include "flutter/generated_plugin_registrant.h"
#include "rust_api.h"
#include "utils.h"

namespace {

using flutter::EncodableMap;
using flutter::EncodableValue;
using flutter::MethodChannel;
using flutter::MethodResult;
using Microsoft::WRL::Callback;
using Microsoft::WRL::ComPtr;

constexpr wchar_t kSkyHost[] = L"flclash-sky.local";
constexpr wchar_t kSkyOrigin[] = L"https://flclash-sky.local/";
constexpr wchar_t kSkyDocument[] = L"https://flclash-sky.local/index.html";

struct CoTaskMemFreeDeleter {
  void operator()(wchar_t* value) const { CoTaskMemFree(value); }
};
using ComString = std::unique_ptr<wchar_t, CoTaskMemFreeDeleter>;

std::wstring WideFromUtf8(const std::string& value) {
  const int count = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS,
                                       value.c_str(), -1, nullptr, 0);
  if (count == 0) {
    return {};
  }
  std::wstring wide(count, L'\0');
  MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, value.c_str(), -1,
                      wide.data(), count);
  wide.pop_back();
  return wide;
}

template <typename T>
const T* Argument(const EncodableValue* value, const char* key = nullptr) {
  if (key == nullptr) {
    return value ? std::get_if<T>(value) : nullptr;
  }
  const auto* map = value ? std::get_if<EncodableMap>(value) : nullptr;
  if (!map) {
    return nullptr;
  }
  const auto found = map->find(EncodableValue(key));
  return found == map->end() ? nullptr : std::get_if<T>(&found->second);
}

class SkySession : public std::enable_shared_from_this<SkySession> {
 public:
  SkySession(HWND parent, MethodChannel<EncodableValue>& channel,
             std::unique_ptr<MethodResult<EncodableValue>> result)
      : parent_(parent), channel_(channel), open_result_(std::move(result)) {}

  ~SkySession() {
    if (open_result_) {
      open_result_->Error("closed", "The Sky view was closed.");
    }
    if (controller_) {
      controller_->Close();
    }
  }

  void Open(std::wstring directory, const std::wstring& profile) {
    const auto weak = weak_from_this();
    const HRESULT started = CreateCoreWebView2EnvironmentWithOptions(
        nullptr, profile.c_str(), nullptr,
        Callback<ICoreWebView2CreateCoreWebView2EnvironmentCompletedHandler>(
            [weak, directory = std::move(directory)](
                HRESULT status, ICoreWebView2Environment* environment) {
              if (const auto self = weak.lock()) {
                if (FAILED(status)) {
                  self->RuntimeError(status);
                } else {
                  self->CreateController(environment, directory);
                }
              }
              return S_OK;
            }).Get());
    if (FAILED(started)) {
      RuntimeError(started);
    }
  }

  HRESULT Send(const std::wstring& json) {
    if (!webview_) {
      return E_UNEXPECTED;
    }
    LPWSTR raw_source = nullptr;
    const HRESULT status = webview_->get_Source(&raw_source);
    const ComString source(raw_source);
    if (FAILED(status) || !source ||
        std::wstring_view(source.get()) != kSkyDocument) {
      return E_ACCESSDENIED;
    }
    return webview_->PostWebMessageAsJson(json.c_str());
  }

  void SetBounds(RECT bounds) {
    bounds_ = bounds;
    UpdateVisibility();
  }

  void SetVisible(bool visible) {
    visible_ = visible;
    UpdateVisibility();
  }

  void ParentMoved() {
    if (controller_) {
      controller_->NotifyParentWindowPositionChanged();
    }
  }

 private:
  void CreateController(ICoreWebView2Environment* environment,
                        const std::wstring& directory) {
    environment_ = environment;
    const auto weak = weak_from_this();
    const HRESULT started = environment->CreateCoreWebView2Controller(
        parent_,
        Callback<ICoreWebView2CreateCoreWebView2ControllerCompletedHandler>(
            [weak, directory](HRESULT status, ICoreWebView2Controller* controller) {
              if (const auto self = weak.lock()) {
                if (SUCCEEDED(status)) {
                  self->controller_ = controller;
                  status = self->Configure(directory);
                }
                if (FAILED(status)) {
                  self->RuntimeError(status);
                } else {
                  self->open_result_->Success();
                  self->open_result_.reset();
                }
              }
              return S_OK;
            }).Get());
    if (FAILED(started)) {
      RuntimeError(started);
    }
  }

  HRESULT Configure(const std::wstring& directory) {
    ComPtr<ICoreWebView2_22> restricted;
    ComPtr<ICoreWebView2Settings> settings;
    if (FAILED(controller_->put_IsVisible(FALSE)) ||
        FAILED(controller_->get_CoreWebView2(&webview_)) ||
        FAILED(webview_.As(&restricted)) ||
        FAILED(webview_->get_Settings(&settings)) ||
        FAILED(settings->put_AreDefaultContextMenusEnabled(FALSE)) ||
        FAILED(settings->put_AreDevToolsEnabled(FALSE)) ||
        FAILED(settings->put_IsZoomControlEnabled(FALSE)) ||
        FAILED(settings->put_IsStatusBarEnabled(FALSE)) ||
        FAILED(settings->put_AreDefaultScriptDialogsEnabled(FALSE)) ||
        FAILED(restricted->SetVirtualHostNameToFolderMapping(
            kSkyHost, directory.c_str(), COREWEBVIEW2_HOST_RESOURCE_ACCESS_KIND_DENY)) ||
        FAILED(restricted->AddWebResourceRequestedFilterWithRequestSourceKinds(
            L"*", COREWEBVIEW2_WEB_RESOURCE_CONTEXT_ALL,
            COREWEBVIEW2_WEB_RESOURCE_REQUEST_SOURCE_KINDS_ALL))) {
      return E_FAIL;
    }

    EventRegistrationToken event{};
    const auto weak = weak_from_this();
    if (FAILED(webview_->add_NavigationStarting(
            Callback<ICoreWebView2NavigationStartingEventHandler>(
                [weak](ICoreWebView2*, ICoreWebView2NavigationStartingEventArgs* args) {
                  LPWSTR raw_uri = nullptr;
                  const HRESULT status = args->get_Uri(&raw_uri);
                  const ComString uri(raw_uri);
                  const auto self = weak.lock();
                  if (!self || self->navigation_started_ || FAILED(status) ||
                      !uri || std::wstring_view(uri.get()) != kSkyDocument) {
                    return args->put_Cancel(TRUE);
                  }
                  self->navigation_started_ = true;
                  return args->get_NavigationId(&self->navigation_id_);
                }).Get(), &event)) ||
        FAILED(webview_->add_FrameNavigationStarting(
            Callback<ICoreWebView2NavigationStartingEventHandler>(
                [](ICoreWebView2*, ICoreWebView2NavigationStartingEventArgs* args) {
                  return args->put_Cancel(TRUE);
                }).Get(), &event)) ||
        FAILED(webview_->add_NewWindowRequested(
            Callback<ICoreWebView2NewWindowRequestedEventHandler>(
                [](ICoreWebView2*, ICoreWebView2NewWindowRequestedEventArgs* args) {
                  return args->put_Handled(TRUE);
                }).Get(), &event)) ||
        FAILED(restricted->add_LaunchingExternalUriScheme(
            Callback<ICoreWebView2LaunchingExternalUriSchemeEventHandler>(
                [](ICoreWebView2*, ICoreWebView2LaunchingExternalUriSchemeEventArgs* args) {
                  return args->put_Cancel(TRUE);
                }).Get(), &event)) ||
        FAILED(restricted->add_DownloadStarting(
            Callback<ICoreWebView2DownloadStartingEventHandler>(
                [](ICoreWebView2*, ICoreWebView2DownloadStartingEventArgs* args) {
                  return args->put_Cancel(TRUE);
                }).Get(), &event)) ||
        FAILED(webview_->add_WebResourceRequested(
            Callback<ICoreWebView2WebResourceRequestedEventHandler>(
                [weak](ICoreWebView2*, ICoreWebView2WebResourceRequestedEventArgs* args) {
                  const auto self = weak.lock();
                  return self ? self->FilterResource(args) : E_ABORT;
                }).Get(), &event)) ||
        FAILED(webview_->add_WebMessageReceived(
            Callback<ICoreWebView2WebMessageReceivedEventHandler>(
                [weak](ICoreWebView2*, ICoreWebView2WebMessageReceivedEventArgs* args) {
                  const auto self = weak.lock();
                  return self ? self->Receive(args) : E_ABORT;
                }).Get(), &event)) ||
        FAILED(webview_->add_NavigationCompleted(
            Callback<ICoreWebView2NavigationCompletedEventHandler>(
                [weak](ICoreWebView2*, ICoreWebView2NavigationCompletedEventArgs* args) {
                  if (const auto self = weak.lock()) {
                    UINT64 id = 0;
                    BOOL success = FALSE;
                    if (SUCCEEDED(args->get_NavigationId(&id)) &&
                        self->navigation_started_ && id == self->navigation_id_ &&
                        SUCCEEDED(args->get_IsSuccess(&success)) && !success) {
                      self->channel_.InvokeMethod(
                          "error", std::make_unique<EncodableValue>(
                              "Sky could not load its local index.html."));
                    }
                  }
                  return S_OK;
                }).Get(), &event)) ||
        FAILED(controller_->add_MoveFocusRequested(
            Callback<ICoreWebView2MoveFocusRequestedEventHandler>(
                [](ICoreWebView2Controller* controller,
                   ICoreWebView2MoveFocusRequestedEventArgs* args) {
                  COREWEBVIEW2_MOVE_FOCUS_REASON reason;
                  const HRESULT status = args->get_Reason(&reason);
                  if (FAILED(status)) {
                    return status;
                  }
                  controller->MoveFocus(reason);
                  return args->put_Handled(TRUE);
                }).Get(), &event))) {
      return E_FAIL;
    }
    UpdateVisibility();
    return webview_->Navigate(kSkyDocument);
  }

  HRESULT FilterResource(ICoreWebView2WebResourceRequestedEventArgs* args) {
    ComPtr<ICoreWebView2WebResourceRequest> request;
    LPWSTR raw_uri = nullptr;
    auto status = args->get_Request(&request);
    if (SUCCEEDED(status)) {
      status = request->get_Uri(&raw_uri);
    }
    const ComString uri(raw_uri);
    if (SUCCEEDED(status) && uri) {
      const std::wstring_view url(uri.get());
      const size_t origin_length = std::size(kSkyOrigin) - 1;
      if (url.substr(0, origin_length) == kSkyOrigin) {
        const auto asset = url.substr(origin_length);
        if (asset == L"index.html" || asset == L"app.js" ||
            asset == L"styles.css" || asset == L"app-icon.svg" ||
            asset == L"inter.css" || asset == L"Inter-Variable.ttf") {
          return S_OK;
        }
      }
    }
    ComPtr<ICoreWebView2WebResourceResponse> blocked;
    status = environment_->CreateWebResourceResponse(
        nullptr, 403, L"Forbidden", L"Content-Length: 0", &blocked);
    return FAILED(status) ? status : args->put_Response(blocked.Get());
  }

  HRESULT Receive(ICoreWebView2WebMessageReceivedEventArgs* args) {
    LPWSTR raw_source = nullptr;
    const HRESULT status = args->get_Source(&raw_source);
    const ComString source(raw_source);
    if (FAILED(status) || !source ||
        std::wstring_view(source.get()) != kSkyDocument) {
      return S_OK;
    }
    LPWSTR raw_json = nullptr;
    const HRESULT json_status = args->get_WebMessageAsJson(&raw_json);
    const ComString json(raw_json);
    if (SUCCEEDED(json_status)) {
      channel_.InvokeMethod("message",
          std::make_unique<EncodableValue>(Utf8FromUtf16(json.get())));
    }
    return json_status;
  }

  void RuntimeError(HRESULT status) {
    if (controller_) {
      controller_->Close();
      controller_.Reset();
      webview_.Reset();
    }
    open_result_->Error(
        "webview2_unavailable",
        "Sky could not start WebView2. Install or update the Microsoft Edge WebView2 Runtime.",
        EncodableValue(static_cast<int32_t>(status)));
    open_result_.reset();
  }

  void UpdateVisibility() {
    if (!controller_) {
      return;
    }
    const bool show = visible_ && bounds_.right > bounds_.left &&
                      bounds_.bottom > bounds_.top;
    controller_->put_Bounds(bounds_);
    controller_->put_IsVisible(show);
    if (show && !shown_ && GetFocus() == parent_) {
      controller_->MoveFocus(COREWEBVIEW2_MOVE_FOCUS_REASON_PROGRAMMATIC);
    } else if (!show && shown_ && IsChild(parent_, GetFocus())) {
      SetFocus(parent_);
    }
    shown_ = show;
  }

  HWND parent_;
  MethodChannel<EncodableValue>& channel_;
  std::unique_ptr<MethodResult<EncodableValue>> open_result_;
  ComPtr<ICoreWebView2Environment> environment_;
  ComPtr<ICoreWebView2Controller> controller_;
  ComPtr<ICoreWebView2> webview_;
  RECT bounds_{};
  UINT64 navigation_id_ = 0;
  bool navigation_started_ = false;
  bool visible_ = false;
  bool shown_ = false;
};

}  // namespace

class FlutterWindow::SkyWebView {
 public:
  SkyWebView(HWND parent, flutter::BinaryMessenger* messenger)
      : parent_(parent),
        channel_(messenger, "flclash/sky_ui",
                 &flutter::StandardMethodCodec::GetInstance()) {
    channel_.SetMethodCallHandler(
        [this](const auto& call, auto result) {
          const auto& method = call.method_name();
          const auto* args = call.arguments();
          if (method == "open") {
            const auto* directory = Argument<std::string>(args, "directory");
            const auto path = directory ? WideFromUtf8(*directory) : L"";
            const auto index = std::filesystem::path(path) / L"index.html";
            std::error_code error;
            if (!std::filesystem::path(path).is_absolute() ||
                !std::filesystem::is_regular_file(index, error)) {
              result->Error("invalid_assets", "The Sky asset directory has no index.html.");
              return;
            }
            PWSTR raw_profile = nullptr;
            const auto status = SHGetKnownFolderPath(
                FOLDERID_LocalAppData, 0, nullptr, &raw_profile);
            const ComString profile(raw_profile);
            if (FAILED(status)) {
              result->Error("profile", "Sky could not find the local app data folder.");
              return;
            }
            session_.reset();
            session_ = std::make_shared<SkySession>(
                parent_, channel_, std::move(result));
            session_->Open(path, std::wstring(profile.get()) + L"\\FlClash\\SkyWebView2");
            return;
          }
          if (method == "close") {
            session_.reset();
          } else if (method == "bounds") {
            const auto* left = Argument<int32_t>(args, "left");
            const auto* top = Argument<int32_t>(args, "top");
            const auto* width = Argument<int32_t>(args, "width");
            const auto* height = Argument<int32_t>(args, "height");
            if (!left || !top || !width || !height) {
              result->Error("invalid_bounds", "Sky needs four integer bounds.");
              return;
            }
            if (session_) {
              session_->SetBounds({*left, *top, *left + *width, *top + *height});
            }
          } else if (method == "visible") {
            const auto* value = Argument<bool>(args);
            if (!value) {
              result->Error("invalid_visibility", "Sky needs a boolean visibility.");
              return;
            }
            if (session_) {
              session_->SetVisible(*value);
            }
          } else if (method == "send") {
            const auto* json = Argument<std::string>(args);
            if (!json || !session_ || FAILED(session_->Send(WideFromUtf8(*json)))) {
              result->Error("send_failed", "Sky could not receive the browser message.");
              return;
            }
          } else {
            result->NotImplemented();
            return;
          }
          result->Success();
        });
  }

  ~SkyWebView() { channel_.SetMethodCallHandler(nullptr); }

  void ParentMoved() {
    if (session_) {
      session_->ParentMoved();
    }
  }

 private:
  HWND parent_;
  MethodChannel<EncodableValue> channel_;
  std::shared_ptr<SkySession> session_;
};

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project),
      window_message_(RustApiFunction<WindowMessageFunction>(
          "flclash_window_message")) {}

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
  const HWND flutter_view = flutter_controller_->view()->GetNativeWindow();
  SetChildContent(flutter_view);
  sky_webview_ = std::make_unique<SkyWebView>(
      flutter_view, flutter_controller_->engine()->messenger());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {

  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  sky_webview_.reset();
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (sky_webview_ && (message == WM_MOVE || message == WM_MOVING)) {
    sky_webview_->ParentMoved();
  }
  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    // The engine hides the view only once it is sized to zero, and hiding or
    // minimizing the top-level window never resizes it: rust_api consumes a
    // minimize's WM_SIZE.
    if (message == WM_SHOWWINDOW || message == WM_SIZE) {
      flutter_controller_->engine()->ProcessExternalWindowMessage(
          flutter_controller_->view()->GetNativeWindow(), message, wparam,
          lparam);
    }
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
    LRESULT window_result = 0;
    if (window_message_ != nullptr &&
        window_message_(hwnd, message, wparam, lparam, &window_result)) {
      return window_result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
