// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

// The concealed clipboard on Windows (`tom_secrets_desktop/clipboard`): a
// copied value placed as text together with the formats that keep it out
// of the clipboard history (Win+V), the cloud clipboard and clipboard
// monitors, and cleared only while the clipboard still holds that copy.
// Plain Win32, no Flutter: the plugin calls it, and its test builds alone.

#ifndef TOM_SECRETS_DESKTOP_CLIPBOARD_WINDOWS_H_
#define TOM_SECRETS_DESKTOP_CLIPBOARD_WINDOWS_H_

#include <windows.h>

#include <optional>
#include <string>

namespace tom_secrets_desktop {

// The registered clipboard formats a concealed copy carries beside
// CF_UNICODETEXT (learn.microsoft.com, "Clipboard Formats": the cloud
// clipboard and clipboard history formats).
inline constexpr wchar_t kExcludeFromMonitors[] =
    L"ExcludeClipboardContentFromMonitorProcessing";
inline constexpr wchar_t kCanIncludeInHistory[] =
    L"CanIncludeInClipboardHistory";
inline constexpr wchar_t kCanUploadToCloud[] = L"CanUploadToCloudClipboard";

// Places `text` on the clipboard owned by `owner` (may be null): the
// clipboard emptied, then ExcludeClipboardContentFromMonitorProcessing (any
// data), CanIncludeInClipboardHistory (DWORD 0), CanUploadToCloudClipboard
// (DWORD 0) and CF_UNICODETEXT. Answers the clipboard sequence number after
// the copy, or nothing when the clipboard could not be opened or the copy
// not placed (the clipboard is then left empty, never holding the text
// without its markers).
std::optional<DWORD> PlaceConcealed(HWND owner, const std::wstring& text);

// Empties the clipboard when its sequence number is still `sequence` (the
// copy `PlaceConcealed` made is still what it holds); whether it did.
bool ClearIfUnchanged(HWND owner, DWORD sequence);

// UTF-8 as UTF-16.
std::wstring Utf8ToWide(const std::string& text);

}  // namespace tom_secrets_desktop

#endif  // TOM_SECRETS_DESKTOP_CLIPBOARD_WINDOWS_H_
