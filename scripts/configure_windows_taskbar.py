"""Apply stable taskbar identity to the generated Flutter Windows runner."""
from pathlib import Path
import shutil

ROOT = Path(__file__).resolve().parents[1]
RUNNER = ROOT / "windows" / "runner"


def replace_once(path, old, new):
    source = path.read_text(encoding="utf-8")
    if new in source:
        return
    if source.count(old) != 1:
        raise RuntimeError(f"Flutter runner template changed: {path.name}: {old}")
    path.write_text(source.replace(old, new, 1), encoding="utf-8")


shutil.copyfile(ROOT / "scripts" / "windows_taskbar_identity.h",
                RUNNER / "serverbox_taskbar_identity.h")
main = RUNNER / "main.cpp"
replace_once(main, '#include "utils.h"',
             '#include "utils.h"\n#include "serverbox_taskbar_identity.h"')
replace_once(main, "  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);",
             """  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
  if (std::wstring(command_line) == L"--serverbox-taskbar-check") {
    const int result = serverbox::CheckTaskbarIdentity(instance);
    ::CoUninitialize();
    return result;
  }
  serverbox::SetProcessIdentity();""")
window = RUNNER / "flutter_window.cpp"
replace_once(window, '#include "flutter_window.h"',
             '#include "flutter_window.h"\n#include "serverbox_taskbar_identity.h"')
replace_once(window, "  RECT frame = GetClientArea();",
             """  // Set the window identity before creating the Flutter view or showing it.
  serverbox::SetWindowIdentity(GetHandle());
  RECT frame = GetClientArea();""")
