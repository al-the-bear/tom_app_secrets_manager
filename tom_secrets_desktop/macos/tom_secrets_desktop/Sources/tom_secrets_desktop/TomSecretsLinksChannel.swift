// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

import Cocoa
import FlutterMacOS

/// Links opened by the OS: invitations (`tsm-invite`, protocol.md 6.19) and
/// requested entries (`tsm-entry`, 5.11). The app's Info.plist registers
/// the schemes, macOS hands an opened link
/// to the running app (starting it first), and Flutter's application
/// delegate passes it to its lifecycle delegates. A link that comes before
/// Dart asked (`take`, at the start) is kept until then; later ones are
/// pushed (`link`).
final class TomSecretsLinks: NSObject, FlutterAppLifecycleDelegate {
  static let shared = TomSecretsLinks()

  private var channel: FlutterMethodChannel?
  private var pending: [String] = []
  private var ready = false

  static func register(registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: "tom_secrets_desktop/links", binaryMessenger: registrar.messenger)
    shared.channel = channel
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "take":
        result(shared.pending)
        shared.pending = []
        shared.ready = true
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    registrar.addApplicationDelegate(shared)
  }

  func handleOpen(_ urls: [URL]) -> Bool {
    var taken = false
    for url in urls
    where ["tsm-invite", "tsm-entry"].contains(url.scheme?.lowercased() ?? "") {
      deliver(url.absoluteString)
      taken = true
    }
    return taken
  }

  private func deliver(_ link: String) {
    if ready, let channel = channel {
      channel.invokeMethod("link", arguments: link)
    } else {
      pending.append(link)
    }
  }
}
