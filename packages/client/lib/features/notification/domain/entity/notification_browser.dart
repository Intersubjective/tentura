/// Where the person runs the app, as far as it changes how they can turn
/// notifications on.
enum NotificationBrowser {
  /// Chrome or Edge in a tab, on a computer or Android.
  chromiumTab,

  /// Firefox in a tab on a computer.
  desktopFirefoxTab,

  /// Safari in a tab on a Mac.
  macSafariTab,

  /// Safari on an iPhone, where only the Home Screen app gets notifications.
  iphoneSafariTab,

  /// The app on an iPhone's Home Screen.
  iphoneApp,

  /// Any other browser tab.
  otherTab,

  /// Any other installed app, native or web.
  otherApp;

  /// [userAgent] is null outside a web build.
  factory NotificationBrowser.detect({
    required String? userAgent,
    required bool isInstalledWebApp,
  }) {
    if (userAgent == null) return otherApp;
    final isIphone = userAgent.contains('iPhone');
    if (isInstalledWebApp) return isIphone ? iphoneApp : otherApp;
    // Each pattern is anchored to the end of the string, so browsers that add
    // their own token to these engines' user agents stay unrecognised.
    bool endsWith(String pattern) => RegExp('$pattern\$').hasMatch(userAgent);
    const webKit = r'\(KHTML, like Gecko\) ';
    if (isIphone) {
      return endsWith('${webKit}Version/[\\d.]+ Mobile/\\w+ Safari/[\\d.]+')
          ? iphoneSafariTab
          : otherTab;
    }
    // Headless Chrome, which drives the web tests, names itself differently.
    const chrome = r'(Headless)?Chrome/[\d.]+ (Mobile )?Safari/[\d.]+';
    const edge = r'( (Edg|EdgA)/[\d.]+)?';
    if (endsWith('$webKit$chrome$edge')) {
      return chromiumTab;
    }
    if (endsWith(
      r'\((Windows|Macintosh|X11)[^)]*\) Gecko/\d+ Firefox/[\d.]+',
    )) {
      return desktopFirefoxTab;
    }
    if (endsWith(
      'Macintosh.*${webKit}Version/[\\d.]+ Safari/[\\d.]+',
    )) {
      return macSafariTab;
    }
    return otherTab;
  }
}
