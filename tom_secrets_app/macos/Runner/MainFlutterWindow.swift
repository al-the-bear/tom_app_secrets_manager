import Cocoa
import FlutterMacOS
import window_manager

class MainFlutterWindow: NSWindow {
  // macOS App Nap throttles an app whose window is hidden or covered: its
  // timers and socket events wait seconds to minutes (measured: reading a
  // vault another device changed took up to 99 s, 2 ms in front). The app
  // answers the service's approval prompts and follows vaults other devices
  // change while it sits behind other windows or in the menu bar, so it
  // opts out of App Nap for as long as it runs; idle system sleep stays
  // allowed. The one window lives as long as the app.
  private var appNapActivity: NSObjectProtocol?

  override func awakeFromNib() {
    appNapActivity = ProcessInfo.processInfo.beginActivity(
      options: [.userInitiatedAllowingIdleSystemSleep],
      reason: "Answers approval prompts and follows vault changes in the background"
    )

    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)

    super.awakeFromNib()
  }

  // window_manager: the window starts hidden and is shown by the app (not at
  // all when it starts at login with --hidden, DP-30).
  override public func order(_ place: NSWindow.OrderingMode, relativeTo otherWin: Int) {
    super.order(place, relativeTo: otherWin)
    hiddenWindowAtLaunch()
  }
}
