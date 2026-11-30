// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

#include "clipboard_windows.h"

#include <cstring>

namespace tom_secrets_desktop {

namespace {

// Another program may hold the clipboard for a moment: a few tries.
bool OpenWithRetry(HWND owner) {
  for (int attempt = 0; attempt < 10; ++attempt) {
    if (OpenClipboard(owner)) return true;
    Sleep(20);
  }
  return false;
}

// `size` bytes of `data` as a movable global the clipboard takes over;
// freed here when the clipboard refuses it.
bool SetBytes(UINT format, const void* data, size_t size) {
  HGLOBAL memory = GlobalAlloc(GMEM_MOVEABLE, size);
  if (memory == nullptr) return false;
  void* target = GlobalLock(memory);
  if (target == nullptr) {
    GlobalFree(memory);
    return false;
  }
  std::memcpy(target, data, size);
  GlobalUnlock(memory);
  if (SetClipboardData(format, memory) == nullptr) {
    GlobalFree(memory);
    return false;
  }
  return true;
}

bool SetDword(const wchar_t* name, DWORD value) {
  const UINT format = RegisterClipboardFormatW(name);
  if (format == 0) return false;
  return SetBytes(format, std::addressof(value), sizeof(value));
}

bool PlaceAll(const std::wstring& text) {
  if (EmptyClipboard() == FALSE) return false;
  // The markers first: no monitor sees the text without them.
  if (!SetDword(kExcludeFromMonitors, 0)) return false;
  if (!SetDword(kCanIncludeInHistory, 0)) return false;
  if (!SetDword(kCanUploadToCloud, 0)) return false;
  return SetBytes(CF_UNICODETEXT, text.c_str(),
                  (text.size() + 1) * sizeof(wchar_t));
}

}  // namespace

std::optional<DWORD> PlaceConcealed(HWND owner, const std::wstring& text) {
  if (!OpenWithRetry(owner)) return std::nullopt;
  const bool placed = PlaceAll(text);
  if (!placed) EmptyClipboard();
  CloseClipboard();
  if (!placed) return std::nullopt;
  return GetClipboardSequenceNumber();
}

bool ClearIfUnchanged(HWND owner, DWORD sequence) {
  if (GetClipboardSequenceNumber() != sequence) return false;
  if (!OpenWithRetry(owner)) return false;
  // Checked again with the clipboard held: nobody copies in between.
  bool cleared = false;
  if (GetClipboardSequenceNumber() == sequence) {
    cleared = EmptyClipboard() != FALSE;
  }
  CloseClipboard();
  return cleared;
}

std::wstring Utf8ToWide(const std::string& text) {
  if (text.empty()) return std::wstring();
  const int length = MultiByteToWideChar(
      CP_UTF8, 0, text.data(), static_cast<int>(text.size()), nullptr, 0);
  if (length <= 0) return std::wstring();
  std::wstring wide(static_cast<size_t>(length), L'\0');
  MultiByteToWideChar(CP_UTF8, 0, text.data(), static_cast<int>(text.size()),
                      wide.data(), length);
  return wide;
}

}  // namespace tom_secrets_desktop
