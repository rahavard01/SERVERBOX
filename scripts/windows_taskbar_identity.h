#pragma once

#include <windows.h>
#include <shellapi.h>
#include <cwchar>
#include <shobjidl.h>
#include <propsys.h>
#include <propvarutil.h>
#include <filesystem>
#include <string>
#include <vector>

#pragma comment(lib, "shell32.lib")
#pragma comment(lib, "propsys.lib")
#pragma comment(lib, "ole32.lib")

namespace serverbox {
inline constexpr wchar_t kAppId[] = L"com.serverbox.SERVERBOX";
// System.AppUserModel property set, defined by the Windows Shell SDK.
// Keep these constants local so generated runner builds need no GUID library.
inline constexpr GUID kAppModel = {0x9f4c2855, 0x9f79, 0x4b39,
    {0xa8, 0xd0, 0xe1, 0xd4, 0x2d, 0xe1, 0xd5, 0xf3}};
inline constexpr PROPERTYKEY kRelaunch = {kAppModel, 2};
inline constexpr PROPERTYKEY kIcon = {kAppModel, 3};
inline constexpr PROPERTYKEY kDisplayName = {kAppModel, 4};
inline constexpr PROPERTYKEY kWindowId = {kAppModel, 5};

inline std::filesystem::path ExecutablePath() {
  std::vector<wchar_t> path(32768);
  const DWORD size = GetModuleFileNameW(nullptr, path.data(),
                                        static_cast<DWORD>(path.size()));
  if (size == 0 || size >= path.size()) return {};
  return std::filesystem::path(std::wstring(path.data(), size));
}

inline bool SameName(const std::filesystem::path& path, const wchar_t* name) {
  return _wcsicmp(path.filename().c_str(), name) == 0;
}

inline std::filesystem::path StableLauncher(const std::filesystem::path& exe) {
  const auto dir = exe.parent_path();
  std::filesystem::path root;
  if (SameName(dir, L"app")) {
    root = dir.parent_path();
  } else if (SameName(dir.parent_path(), L"versions") &&
             SameName(dir.parent_path().parent_path(), L".serverbox-update")) {
    root = dir.parent_path().parent_path().parent_path();
  } else {
    return {};
  }
  if (root.empty()) return {};
  const auto launcher = root / L"serverbox.exe";
  std::error_code ec;
  if (!std::filesystem::is_regular_file(launcher, ec) || ec) return {};
  return launcher;
}

inline HRESULT WriteString(IPropertyStore* store, const PROPERTYKEY& key,
                           const std::wstring& text) {
  PROPVARIANT value;
  PropVariantInit(&value);
  HRESULT hr = InitPropVariantFromString(text.c_str(), &value);
  if (SUCCEEDED(hr)) hr = store->SetValue(key, value);
  PropVariantClear(&value);
  return hr;
}

inline bool ReadStringEquals(IPropertyStore* store, const PROPERTYKEY& key,
                             const std::wstring& expected) {
  PROPVARIANT value;
  PropVariantInit(&value);
  const HRESULT hr = store->GetValue(key, &value);
  const bool matches = SUCCEEDED(hr) && value.vt == VT_LPWSTR &&
                       value.pwszVal && expected == value.pwszVal;
  PropVariantClear(&value);
  return matches;
}

inline bool ApplyWindowIdentity(HWND hwnd,
                                const std::filesystem::path& launcher) {
  if (launcher.empty()) return false;
  IPropertyStore* store = nullptr;
  if (FAILED(SHGetPropertyStoreForWindow(hwnd, IID_PPV_ARGS(&store)))) {
    return false;
  }
  const auto path = launcher.wstring();
  // Relaunch metadata must be written before the explicit window AppID.
  HRESULT hr = WriteString(store, kRelaunch, L"\"" + path + L"\"");
  if (SUCCEEDED(hr)) hr = WriteString(store, kDisplayName, L"SERVERBOX");
  if (SUCCEEDED(hr)) hr = WriteString(store, kIcon, path + L",0");
  if (SUCCEEDED(hr)) hr = WriteString(store, kWindowId, kAppId);
  // Window property stores do not require Commit (unlike shortcut stores).
  const bool ok = SUCCEEDED(hr);
  store->Release();
  return ok;
}

inline void SetProcessIdentity() {
  if (!StableLauncher(ExecutablePath()).empty())
    SetCurrentProcessExplicitAppUserModelID(kAppId);
}

inline void SetWindowIdentity(HWND hwnd) {
  ApplyWindowIdentity(hwnd, StableLauncher(ExecutablePath()));
}

// CI uses the packaged runner, in both baseline and versioned directories.
// Verify the real Windows property store rather than just matching source text.
inline int CheckTaskbarIdentity(HINSTANCE instance) {
  const auto launcher = StableLauncher(ExecutablePath());
  std::vector<wchar_t> expected(32768);
  const DWORD n = GetEnvironmentVariableW(L"SERVERBOX_EXPECTED_LAUNCHER",
      expected.data(), static_cast<DWORD>(expected.size()));
  if (!n || n >= expected.size() ||
      _wcsicmp(launcher.c_str(), expected.data()) != 0) return 21;
  SetProcessIdentity();
  PWSTR process_id = nullptr;
  const HRESULT id_hr = GetCurrentProcessExplicitAppUserModelID(&process_id);
  const bool id_ok = SUCCEEDED(id_hr) && process_id &&
                     std::wstring(process_id) == kAppId;
  CoTaskMemFree(process_id);
  if (!id_ok) return 22;
  HWND hwnd = CreateWindowExW(0, L"STATIC", L"SERVERBOX taskbar check",
      WS_OVERLAPPEDWINDOW, 0, 0, 100, 100, nullptr, nullptr, instance, nullptr);
  if (!hwnd) return 23;
  bool ok = ApplyWindowIdentity(hwnd, launcher);
  IPropertyStore* store = nullptr;
  if (ok && SUCCEEDED(SHGetPropertyStoreForWindow(hwnd, IID_PPV_ARGS(&store)))) {
    const auto path = launcher.wstring();
    ok = ReadStringEquals(store, kRelaunch, L"\"" + path + L"\"") &&
         ReadStringEquals(store, kDisplayName, L"SERVERBOX") &&
         ReadStringEquals(store, kIcon, path + L",0") &&
         ReadStringEquals(store, kWindowId, kAppId);
    store->Release();
  } else {
    ok = false;
  }
  DestroyWindow(hwnd);
  return ok ? 0 : 24;
}
}  // namespace serverbox
