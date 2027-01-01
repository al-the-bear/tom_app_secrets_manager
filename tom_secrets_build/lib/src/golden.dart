/// The golden baseline's renderings: the widget-test sets of the desktop and
/// phone apps, and the phone app on the iOS Simulator and the Android
/// emulator. Run by the tests of `test/golden/` through the test profiles
/// `golden-baseline`, `golden-compare`, `simulator-baseline` and
/// `simulator-compare` of this package's `buildkit.yaml`
/// (`testkit :test --profile <name>`); the comparison is
/// [secretsCompareBaseline] (`baseline.dart`).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'baseline.dart';

/// `baseline` renders into the baseline folder, `compare` renders again and
/// compares; unset, the golden tests skip.
const String secretsGoldenModeVariable = 'TSM_GOLDEN_MODE';

/// The widget-test sets rendered (`desktop`, `mobile`, comma-separated;
/// default both).
const String secretsGoldenSetsVariable = 'TSM_GOLDEN_SETS';

/// The simulator platforms run (`ios`, `android`; default both).
const String secretsGoldenSimulatorsVariable = 'TSM_GOLDEN_SIMULATORS';

/// The themes of a simulator run (`light`, `dark`; default both).
const String secretsGoldenThemesVariable = 'TSM_GOLDEN_THEMES';

/// The share of pixels an image may differ by, in percent (default 0.5).
const String secretsGoldenThresholdVariable = 'TSM_GOLDEN_THRESHOLD';

/// Where a compare renders (`<out>/rendered`) and reports (`<out>/report`);
/// default `<workspace>/ztmp/compare_baseline_<date>_<time>`.
const String secretsGoldenOutVariable = 'TSM_GOLDEN_OUT';

/// The iOS simulators, `slug=name` pairs separated by `;` (default
/// `iphone-16-pro=iPhone 16 Pro;ipad-pro-13=iPad Pro 13-inch (M4)`).
const String secretsGoldenIosDevicesVariable = 'TSM_GOLDEN_IOS_DEVICES';

/// The Android virtual device (default `Pixel_8_API_35`).
const String secretsGoldenAvdVariable = 'TSM_GOLDEN_AVD';

/// How long one device's `flutter drive` may take, in minutes (default 30):
/// an app that never reports back fails its test instead of holding the
/// run.
const String secretsGoldenDriveMinutesVariable = 'TSM_GOLDEN_DRIVE_MINUTES';

/// The widget-test sets: the package and the test file of each.
const Map<String, ({String package, String file})> secretsGoldenSets = {
  'desktop': (
    package: 'tom_secrets_ui',
    file: 'test/screenshots/desktop_screenshots_test.dart',
  ),
  'mobile': (
    package: 'tom_secrets_mobile',
    file: 'test/screenshots/mobile_screenshots_test.dart',
  ),
};

/// The default iOS simulators, by slug.
const Map<String, String> secretsGoldenIosDevices = {
  'iphone-16-pro': 'iPhone 16 Pro',
  'ipad-pro-13': 'iPad Pro 13-inch (M4)',
};

/// A comma-separated setting of [environment], or [fallback].
List<String> secretsGoldenList(
  Map<String, String> environment,
  String name,
  List<String> fallback,
) {
  final value = environment[name]?.trim() ?? '';
  if (value.isEmpty) return fallback;
  return [
    for (final v in value.split(','))
      if (v.trim().isNotEmpty) v.trim(),
  ];
}

/// The iOS simulators [environment] names, by slug.
Map<String, String> secretsGoldenIosDevicesOf(Map<String, String> environment) {
  final value = environment[secretsGoldenIosDevicesVariable]?.trim() ?? '';
  if (value.isEmpty) return secretsGoldenIosDevices;
  return {
    for (final pair in value.split(';'))
      if (pair.contains('='))
        pair.substring(0, pair.indexOf('=')).trim(): pair
            .substring(pair.indexOf('=') + 1)
            .trim(),
  };
}

/// The compare's folder: [secretsGoldenOutVariable], else
/// `<workspace>/ztmp/compare_baseline_<date>_<time>` ([workspace] the folder
/// holding the apps' repository).
String secretsGoldenOut(
  Map<String, String> environment,
  String workspace, {
  DateTime? now,
}) {
  final named = environment[secretsGoldenOutVariable]?.trim() ?? '';
  if (named.isNotEmpty) return p.absolute(named);
  final n = now ?? DateTime.now();
  String two(int v) => v.toString().padLeft(2, '0');
  final stamp =
      '${n.year % 100}${two(n.month)}${two(n.day)}_${two(n.hour)}${two(n.minute)}';
  return p.join(workspace, 'ztmp', 'compare_baseline_$stamp');
}

/// Runs [executable] with its output kept; throws with the output's end
/// when it fails.
Future<String> _run(
  String what,
  String executable,
  List<String> args, {
  String? workingDirectory,
  Map<String, String>? environment,
  Duration? timeout,
}) async {
  final process = await Process.start(
    executable,
    args,
    workingDirectory: workingDirectory,
    environment: environment,
    runInShell: Platform.isWindows,
  );
  final out = StringBuffer();
  final reading = [
    process.stdout.transform(systemEncoding.decoder).forEach(out.write),
    process.stderr.transform(systemEncoding.decoder).forEach(out.write),
  ];
  var timedOut = false;
  final timer = timeout == null
      ? null
      : Timer(timeout, () {
          timedOut = true;
          process.kill();
        });
  final code = await process.exitCode;
  timer?.cancel();
  await Future.wait(reading);
  if (code != 0 || timedOut) {
    final lines = out.toString().trimRight().split('\n');
    final tail = lines.skip(lines.length > 40 ? lines.length - 40 : 0);
    final why = timedOut
        ? 'did not finish within ${timeout!.inMinutes} minutes (stopped)'
        : 'failed (exit $code)';
    throw StateError('$what $why:\n${tail.join('\n')}');
  }
  return out.toString();
}

/// Renders [set]'s `baseline` group into [into] (`<into>/<set>/...`):
/// `flutter test <file> --tags screenshots --plain-name baseline` in its
/// package, `TSM_BASELINE_DIR` set to [into].
Future<void> secretsRenderGoldenSet(
  String apps,
  String set,
  String into,
) async {
  final target = secretsGoldenSets[set];
  if (target == null) {
    throw ArgumentError('unknown set $set (desktop, mobile)');
  }
  await _run(
    'rendering $set',
    'flutter',
    ['test', target.file, '--tags', 'screenshots', '--plain-name', 'baseline'],
    workingDirectory: p.join(apps, target.package),
    environment: {'TSM_BASELINE_DIR': into},
  );
}

/// Writes the manifest of [dir]: the app's version and the commit of
/// [apps].
Map<String, Object?> secretsWriteGoldenManifest(String apps, String dir) {
  final pubspec = File(p.join(apps, 'tom_secrets_app', 'pubspec.yaml'))
      .readAsStringSync();
  final version =
      RegExp(
        r'^version: (\S+)$',
        multiLine: true,
      ).firstMatch(pubspec)?.group(1) ??
      'unknown';
  final head = Process.runSync('git', [
    'rev-parse',
    'HEAD',
  ], workingDirectory: apps);
  return secretsWriteBaselineManifest(
    dir,
    appVersion: version,
    commit: '${head.stdout}'.trim(),
  );
}

/// The phone app's `integration_test/baseline_test.dart` driven on the
/// device [id], its screenshots written into [into] (emptied first);
/// answers how many it wrote.
Future<int> _drive(String apps, String id, String into) async {
  final dir = Directory(into);
  if (dir.existsSync()) dir.deleteSync(recursive: true);
  await _run(
    'flutter drive on $id',
    'flutter',
    [
      'drive',
      '--driver=test_driver/integration_test.dart',
      '--target=integration_test/baseline_test.dart',
      '-d',
      id,
    ],
    workingDirectory: p.join(apps, 'tom_secrets_mobile'),
    environment: {'TSM_BASELINE_OUT': into},
    timeout: Duration(
      minutes:
          int.tryParse(
            Platform.environment[secretsGoldenDriveMinutesVariable] ?? '',
          ) ??
          30,
    ),
  );
  return dir.existsSync() ? dir.listSync().whereType<File>().length : 0;
}

/// The id of the available iOS simulator named [name], made from the device
/// type of that name with the newest iOS runtime when there is none.
Future<String> _simulator(String name, void Function(String) log) async {
  // `available` narrows devices and runtimes; with device types it lists
  // none.
  Map<String, Object?> list(String what) => jsonDecode(
    Process.runSync('xcrun', [
          'simctl',
          'list',
          what,
          if (what != 'devicetypes') 'available',
          '-j',
        ]).stdout
        as String,
  ) as Map<String, Object?>;
  final devices = list('devices')['devices']! as Map<String, Object?>;
  for (final runtime in devices.values) {
    for (final d in (runtime! as List).cast<Map<String, Object?>>()) {
      if (d['name'] == name && d['isAvailable'] == true) {
        return d['udid']! as String;
      }
    }
  }
  final types = (list('devicetypes')['devicetypes']! as List)
      .cast<Map<String, Object?>>();
  final type = types.where((t) => t['name'] == name).firstOrNull;
  final runtimes = (list('runtimes')['runtimes']! as List)
      .cast<Map<String, Object?>>()
      .where((r) => r['platform'] == 'iOS' && r['isAvailable'] == true)
      .toList();
  if (type == null || runtimes.isEmpty) {
    throw StateError(
      'no simulator named $name and no device type to make one from '
      '($secretsGoldenIosDevicesVariable names others)',
    );
  }
  final runtime = runtimes.last['identifier']! as String;
  final udid = (await _run('simctl create', 'xcrun', [
    'simctl',
    'create',
    name,
    type['identifier']! as String,
    runtime,
  ])).trim();
  log('made the simulator $name ($udid, $runtime)');
  return udid;
}

/// The phone app on the iOS simulators [devices] (slug → name), in
/// [themes]: each set written to `<out>/ios/<slug>-<theme>/`.
Future<void> secretsGoldenIos(
  String apps,
  String out,
  Map<String, String> devices,
  List<String> themes,
  void Function(String) log,
) async {
  for (final MapEntry(key: slug, value: name) in devices.entries) {
    final udid = await _simulator(name, log);
    await Process.run('xcrun', ['simctl', 'boot', udid]);
    await _run('simctl bootstatus', 'xcrun', [
      'simctl',
      'bootstatus',
      udid,
      '-b',
    ]);
    try {
      for (final theme in themes) {
        await _run('simctl ui appearance', 'xcrun', [
          'simctl',
          'ui',
          udid,
          'appearance',
          theme,
        ]);
        final count = await _drive(
          apps,
          udid,
          p.join(out, 'ios', '$slug-$theme'),
        );
        log('ios/$slug-$theme: $count screenshots');
      }
    } finally {
      await Process.run('xcrun', ['simctl', 'ui', udid, 'appearance', 'light']);
    }
  }
}

/// The phone app on the Android emulator [avd] (started when none runs,
/// stopped again then), in [themes]: each set written to
/// `<out>/android/pixel-8-<theme>/`.
Future<void> secretsGoldenAndroid(
  String apps,
  String out,
  String avd,
  List<String> themes,
  void Function(String) log,
) async {
  final sdk =
      Platform.environment['ANDROID_HOME'] ??
      p.join(Platform.environment['HOME'] ?? '', 'Library', 'Android', 'sdk');
  final adb = p.join(sdk, 'platform-tools', 'adb');
  // An emulator that is up answers as `device`; a stale entry of one that
  // died stays `offline` and is passed over.
  String? running() {
    final lines = '${Process.runSync(adb, ['devices']).stdout}'.split('\n');
    for (final l in lines) {
      final m = RegExp(r'^(emulator-\d+)\tdevice$').firstMatch(l.trim());
      if (m != null) return m.group(1);
    }
    return null;
  }

  Process? started;
  if (running() == null) {
    started = await Process.start(p.join(sdk, 'emulator', 'emulator'), [
      '-avd',
      avd,
      '-no-snapshot',
      '-no-audio',
      '-no-boot-anim',
    ], mode: ProcessStartMode.detached);
  }
  String? serial;
  for (var i = 0; i < 300 && (serial = running()) == null; i++) {
    await Future<void>.delayed(const Duration(seconds: 2));
  }
  if (serial == null) throw StateError('the emulator $avd did not come up');
  for (var i = 0; i < 300; i++) {
    final booted = Process.runSync(adb, [
      '-s',
      serial,
      'shell',
      'getprop',
      'sys.boot_completed',
    ]);
    if ('${booted.stdout}'.trim() == '1') break;
    await Future<void>.delayed(const Duration(seconds: 2));
  }
  // Booted is not ready: flutter finds the device only once its package
  // manager answers (it reads the device's properties through it).
  for (var i = 0; i < 150; i++) {
    final pm = Process.runSync(adb, [
      '-s',
      serial,
      'shell',
      'pm',
      'path',
      'android',
    ]);
    if (pm.exitCode == 0 && '${pm.stdout}'.contains('package:')) break;
    await Future<void>.delayed(const Duration(seconds: 2));
  }
  await Future<void>.delayed(const Duration(seconds: 5));
  try {
    for (final theme in themes) {
      await _run('adb uimode', adb, [
        '-s',
        serial,
        'shell',
        'cmd',
        'uimode',
        'night',
        theme == 'dark' ? 'yes' : 'no',
      ]);
      final count = await _drive(
        apps,
        serial,
        p.join(out, 'android', 'pixel-8-$theme'),
      );
      log('android/pixel-8-$theme: $count screenshots');
    }
  } finally {
    await Process.run(adb, [
      '-s',
      serial,
      'shell',
      'cmd',
      'uimode',
      'night',
      'no',
    ]);
    if (started != null) {
      await Process.run(adb, ['-s', serial, 'emu', 'kill']);
    }
  }
}
