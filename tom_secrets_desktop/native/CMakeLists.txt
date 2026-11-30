# Copyright (c) 2026 Peter Nicolai Alexis Kyaw
# SPDX-License-Identifier: BSD-3-Clause
#
# The native code of tom_secrets_desktop that needs no Flutter, with its
# tests: the concealed clipboard on Windows (the plugin in ../windows
# compiles the same sources). On other systems there is nothing to build.
cmake_minimum_required(VERSION 3.18)
project(tom_secrets_desktop_native VERSION 0.1.0 LANGUAGES CXX)

enable_testing()

if(WIN32)
  add_executable(clipboard_windows_test
    clipboard_windows.cpp clipboard_windows.h clipboard_windows_test.cpp)
  set_target_properties(clipboard_windows_test PROPERTIES
    CXX_STANDARD 17 CXX_STANDARD_REQUIRED ON CXX_EXTENSIONS OFF)
  target_compile_definitions(clipboard_windows_test PRIVATE
    WIN32_LEAN_AND_MEAN NOMINMAX UNICODE _UNICODE)
  if(MSVC)
    target_compile_options(clipboard_windows_test PRIVATE /W4 /utf-8)
  endif()
  # It replaces the clipboard of the session it runs in.
  add_test(NAME clipboard_windows COMMAND clipboard_windows_test)
endif()
