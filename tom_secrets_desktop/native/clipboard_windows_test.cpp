// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

// The concealed clipboard against the real Windows clipboard: the text and
// the three markers with their values, the clear only while the copy is
// still there. `clipboard_windows_test place <text>` places a concealed
// copy and leaves it (the manual check of the clipboard history,
// tom_secrets_build/windows/check_clipboard_history.ps1). Demo text only.
// It replaces what the clipboard of its session holds.

#include "clipboard_windows.h"

#include <cstdio>
#include <cstring>
#include <string>

using tom_secrets_desktop::ClearIfUnchanged;
using tom_secrets_desktop::PlaceConcealed;

namespace {

int failures = 0;

void Check(bool condition, const char* what) {
  if (condition) return;
  ++failures;
  std::fprintf(stderr, "FAILED: %s\n", what);
}

// The DWORD the registered format `name` holds, or -1 when it is absent.
long long Marker(const wchar_t* name) {
  const UINT format = RegisterClipboardFormatW(name);
  if (!IsClipboardFormatAvailable(format)) return -1;
  HANDLE data = GetClipboardData(format);
  if (data == nullptr) return -1;
  if (GlobalSize(data) < sizeof(DWORD)) return -1;
  const DWORD* value = static_cast<const DWORD*>(GlobalLock(data));
  if (value == nullptr) return -1;
  const DWORD copy = *value;
  GlobalUnlock(data);
  return copy;
}

std::wstring Text() {
  HANDLE data = GetClipboardData(CF_UNICODETEXT);
  if (data == nullptr) return std::wstring();
  const wchar_t* text = static_cast<const wchar_t*>(GlobalLock(data));
  if (text == nullptr) return std::wstring();
  std::wstring copy(text);
  GlobalUnlock(data);
  return copy;
}

// In a desktop session other programs (the clipboard history, a
// clipboard manager) open the clipboard for a moment after each change:
// opened with a few tries, as the code under test does.
bool Open() {
  for (int attempt = 0; attempt < 50; ++attempt) {
    if (OpenClipboard(nullptr)) return true;
    Sleep(20);
  }
  return false;
}

bool PlainCopy(const wchar_t* text) {
  if (!Open()) return false;
  EmptyClipboard();
  const size_t size = (wcslen(text) + 1) * sizeof(wchar_t);
  HGLOBAL memory = GlobalAlloc(GMEM_MOVEABLE, size);
  if (memory != nullptr) {
    std::memcpy(GlobalLock(memory), text, size);
    GlobalUnlock(memory);
    SetClipboardData(CF_UNICODETEXT, memory);
  }
  CloseClipboard();
  return true;
}

}  // namespace

int main(int argc, char** argv) {
  if (argc == 3) {
    if (std::strcmp(argv[1], "place") == 0) {
      const auto placed =
          PlaceConcealed(nullptr, tom_secrets_desktop::Utf8ToWide(argv[2]));
      if (!placed) {
        std::printf("not placed\n");
        return 1;
      }
      std::printf("placed %lu\n", static_cast<unsigned long>(*placed));
      return 0;
    }
  }

  const std::wstring demo = L"tsm-demo-concealed-ä中";
  const auto sequence = PlaceConcealed(nullptr, demo);
  Check(sequence.has_value(), "the copy is placed");
  if (!sequence) return 1;
  Check(GetClipboardSequenceNumber() == *sequence,
        "the sequence number answered is the clipboard's");

  Check(Open(), "the clipboard opens");
  Check(Text() == demo, "the text is on the clipboard, Unicode kept");
  Check(Marker(tom_secrets_desktop::kExcludeFromMonitors) >= 0,
        "ExcludeClipboardContentFromMonitorProcessing is present");
  Check(Marker(tom_secrets_desktop::kCanIncludeInHistory) == 0,
        "CanIncludeInClipboardHistory is 0");
  Check(Marker(tom_secrets_desktop::kCanUploadToCloud) == 0,
        "CanUploadToCloudClipboard is 0");
  CloseClipboard();

  // Something else copied since: the clear leaves it.
  Check(PlainCopy(L"tsm-demo-something-else"), "the other copy is placed");
  Check(!ClearIfUnchanged(nullptr, *sequence),
        "a clipboard that changed is not cleared");
  Check(Open(), "the clipboard opens");
  Check(Text() == L"tsm-demo-something-else", "the other copy stays");
  CloseClipboard();

  // Still the concealed copy: cleared, nothing left.
  const auto again = PlaceConcealed(nullptr, demo);
  Check(again.has_value(), "placed again");
  if (again) {
    Check(ClearIfUnchanged(nullptr, *again), "the unchanged copy is cleared");
    Check(Open(), "the clipboard opens");
    Check(Text().empty(), "no text is left");
    Check(CountClipboardFormats() == 0, "no format is left");
    CloseClipboard();
    Check(!ClearIfUnchanged(nullptr, *again), "a second clear does nothing");
  }

  if (failures == 0) std::printf("all clipboard checks passed\n");
  return failures == 0 ? 0 : 1;
}
