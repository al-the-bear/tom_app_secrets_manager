// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// Starting, attaching to and claiming the secrets service on a desktop
/// (part-app, "How it works with the service"), over the admin library tsm
/// uses: the runtime directory, `tomSecretsStartService` with the admin-key
/// handover, the admin key in the OS keychain under the same handle tsm uses
/// (`tsm.admin.<start>`), so the app and tsm share it.
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:tom_core_kernel/tom_core_kernel.dart' show TomTexts;
import 'package:tom_core_storage/io.dart' show TomDesktopSecretStore;
import 'package:tom_core_storage/settings.dart'
    show TomSecretStore, TomSecretStoreAvailability, TomSecretStoreException;
import 'package:tom_secrets_client/admin.dart';
import 'package:tom_secrets_core/tom_secrets_core.dart'
    show
        TomSecretsFirstRun,
        TomSecretsKeychainBundleStore,
        TomSecretsPqcIdentityCrypto,
        TomSecretsStagedSecretStore,
        tomSecretsKeychainItem;
import 'package:tom_secrets_ui/tom_secrets_ui.dart';

import 'remote_service.dart';

/// How the app names itself to the service (shown, never trusted: the
/// service measures the executable).
const Map<String, Object?> tomSecretsAppClient = {
  'name': 'Tom Secrets Manager',
};

/// [TomSecretsAdminChannel] over the admin library's client.
final class TomSecretsAdminClientChannel implements TomSecretsAdminChannel {
  /// The channel of [client].
  TomSecretsAdminClientChannel(this.client);

  /// The admin client.
  final TomSecretsAdminClient client;

  @override
  Future<Map<String, Object?>> request(
    String op, [
    Map<String, Object?> args = const {},
    void Function(int sent, int total)? onProgress,
  ]) => client.request(op, args, onProgress);

  @override
  Stream<Map<String, Object?>> get events => client.events;

  @override
  Future<void> unlockWithBundle(String vault, TomSecretsUnlockBundle bundle) =>
      client.unlockWithBundle(vault, bundle);

  @override
  Future<Map<String, Object?>> requestSealed(
    String op, {
    Map<String, Object?> fields = const {},
    Map<String, List<int>> sealed = const {},
    List<String> open = const [],
  }) => client.requestSealed(op, fields: fields, sealed: sealed, open: open);

  @override
  Future<void> close() => client.close();
}

/// The desktop's [TomSecretsServiceHost].
final class TomSecretsDesktopServiceHost
    implements TomSecretsServiceIdentityHost {
  /// A host for this user's service: [environment] (default the process's;
  /// `TSM_RUNTIME_DIR`, `TSM_DATA_DIR`, `TSM_SERVICE`), the service
  /// executable beside [executableDirectory] (default the app's), the
  /// keychain [keychain] (default the OS keychain, when it answers). Its
  /// texts, and those of the app's own service and the installer on it, are
  /// read under the scope current now (the app constructs it in
  /// `tomSecretsDesktopScope`), or by [texts].
  TomSecretsDesktopServiceHost({
    Map<String, String>? environment,
    String? executableDirectory,
    TomSecretStore? keychain,
    this.endpointInspector = const TomSecretsSystemEndpointInspector(),
    TomSecretsServicePins? pins,
    TomTexts? texts,
  }) : _pins = pins,
       texts = texts ?? TomTexts(),
       environment = environment ?? Platform.environment,
       executableDirectory =
           executableDirectory ?? File(Platform.resolvedExecutable).parent.path,
       _keychain = keychain;

  /// The environment the service is found and started with.
  final Map<String, String> environment;

  /// Reads the texts of the service hosts (`serviceHost.*`).
  final TomTexts texts;

  /// Where the service executable is looked for when `TSM_SERVICE` names
  /// none.
  final String executableDirectory;

  /// Reads who answers on the admin endpoint (protocol.md 6.0).
  final TomSecretsEndpointInspector endpointInspector;

  /// The check every admin connection runs before it sends anything
  /// (protocol.md 6.0): the service expected is `tom_secrets_service`
  /// beside the app, the one in its distribution's `tsm/bin`, or the one
  /// `TSM_SERVICE` names.
  TomSecretsServiceTrust get serviceTrust => TomSecretsServiceTrust(
    executables: tomSecretsExpectedServiceExecutables(
      ownExecutable:
          '$executableDirectory${Platform.pathSeparator}'
          '$tomSecretsAppExecutable',
      environment: environment,
    ),
    inspector: endpointInspector,
    identity: identityTrust,
  );

  TomSecretsServicePins? _pins;

  /// The pins of the services this user's app and `tsm` know (protocol.md
  /// 6.1): the file both share.
  TomSecretsServicePins get pins => _pins ??= TomSecretsPinFile(
    File(tomSecretsPinFile(environment: environment)),
  );

  /// What the service's identity key is checked with: the pins, and the
  /// primitives in this process.
  late final TomSecretsIdentityTrust identityTrust = TomSecretsIdentityTrust(
    pins: pins,
    crypto: const TomSecretsPqcIdentityCrypto(),
  );

  /// What a refusal to send anything came to: an endpoint that is not this
  /// user's service or not pinned yet, or a service whose key changed;
  /// null for any other error.
  static TomSecretsAttach? _refused(TomSecretsAdminException e) =>
      switch (e.kind) {
        tomSecretsServiceUntrusted => TomSecretsServiceUntrusted(
          e.details['reason'] as String?,
          e.message,
          words: e.details['words'] as String?,
        ),
        tomSecretsServiceKeyChanged => TomSecretsServiceKeyChanged(
          e.message,
          pinned: e.details['pinned'] as String?,
          presented: e.details['presented'] as String?,
        ),
        _ => null,
      };

  @override
  Future<TomSecretsAttach> trustService(String words) async {
    final rt = runtime;
    final TomSecretsServiceIdentity presented;
    try {
      presented = await TomSecretsAdminClient.presentedIdentity(
        rt,
        trust: serviceTrust,
      );
    } on TomSecretsAdminException catch (e) {
      if (e.kind == 'not_running') return const TomSecretsNoService();
      final refused = _refused(e);
      if (refused != null) return refused;
      rethrow;
    }
    // What answers now may not be what showed the words.
    if (!tomSecretsIdentityNamedBy(words, presented.publicKey)) {
      return TomSecretsServiceKeyChanged(
        texts.text('serviceHost.identityMismatchMessage.text'),
        pinned: words,
        presented: presented.words,
      );
    }
    await pins.pin(
      identityTrust.host,
      rt.directory,
      presented.publicKey,
      TomSecretsPinSource.trust,
    );
    return attach();
  }

  @override
  Future<TomSecretsAttach> forgetServicePin() async {
    await pins.remove(identityTrust.host, runtime.directory);
    return attach();
  }

  @override
  Future<void> pinDevices(List<Object?> devices) async {
    await tomSecretsPinDevices(pins, devices);
  }

  TomSecretStore? _keychain;
  bool _keychainChecked = false;

  /// The runtime directory of this user's service.
  TomSecretsRuntime get runtime =>
      TomSecretsRuntime.current(environment: environment);

  /// The OS keychain, or null where none answers (an SSH session).
  Future<TomSecretStore?> keychainStore() => _store();

  Future<TomSecretStore?> _store() async {
    if (_keychainChecked || _keychain != null) return _keychain;
    _keychainChecked = true;
    final TomSecretStore store;
    final TomSecretStoreAvailability check;
    if (Platform.isMacOS) {
      // The app's own item, trusting the app alone (configuration.md, The
      // keychain): its admin keys and the remote-admin link key. The items
      // an older version made with the security command line move into it
      // once, for this user's own data directory only (a test's app never
      // takes them).
      final own = TomSecretsKeychainBundleStore(
        tomSecretsKeychainItem(
          account: tomSecretsAppKeychainAccount,
          label: 'Tom Secrets Manager',
        ),
      );
      if ((environment['TSM_DATA_DIR'] ?? '').isEmpty) {
        await own.migrate(tomSecretsIsAdminProgramHandle);
      }
      store = own;
      check = own;
    } else {
      final os = TomDesktopSecretStore(
        service: tomSecretsDesktopKeychainService(environment),
      );
      store = os;
      check = os;
    }
    _keychain = await check.isAvailable() ? store : null;
    return _keychain;
  }

  /// This user's entry of a Windows system install (`tsm install
  /// --system`), whose service runs under its own account and is started
  /// through the service control manager, or null.
  TomSecretsSystemUser? get systemUser {
    if (!Platform.isWindows) return null;
    final install = TomSecretsSystemInstall.read();
    if (install == null || !install.windows) return null;
    return install.userFor(tomSecretsOwnUser());
  }

  /// The service installed on its own for this user (`tsm install`), or
  /// null.
  TomSecretsUserInstall? get userInstall =>
      TomSecretsUserInstall.read(environment: environment);

  /// Where the service executable is: `TSM_SERVICE`, else a Windows system
  /// install's that serves this user ([systemUser]; the browser host and
  /// the helpers beside it are the ones it admits), else the service
  /// installed on its own for this user ([userInstall], which keeps running
  /// when the app quits, is ended or is updated), else the app's own
  /// ([distributionServiceExecutable]).
  String get serviceExecutable {
    final named = environment['TSM_SERVICE'];
    if (named != null) return named;
    if (systemUser != null) {
      final system = TomSecretsSystemInstall.read()?.serviceExecutable;
      if (system != null) return system;
    }
    return userInstall?.serviceExecutable ?? distributionServiceExecutable;
  }

  /// The service the app brings: the first of `tom_secrets_service` beside
  /// the app and the one in the app's distribution (`tsm/bin`,
  /// `tomSecretsServiceCandidates`) that exists, else the one beside the app
  /// (for the message saying it is missing).
  String get distributionServiceExecutable {
    final candidates = tomSecretsServiceCandidates(
      executableDirectory,
      operatingSystem: Platform.operatingSystem,
    );
    return candidates.firstWhere(
      (c) => File(c).existsSync(),
      orElse: () => candidates.first,
    );
  }

  /// `tsm` beside the service executable (the installed one, the
  /// distribution's `tsm/bin`, or a development layout), where the git
  /// integration links its helper.
  String get tsmExecutable => _tsmBeside(serviceExecutable);

  /// `tsm` beside the app's own service, which installs and removes the
  /// service installed on its own.
  String get distributionTsmExecutable =>
      _tsmBeside(distributionServiceExecutable);

  static String _tsmBeside(String service) {
    final cut = service.lastIndexOf(RegExp(r'[/\\]'));
    final dir = cut < 0 ? '.' : service.substring(0, cut);
    return '$dir${Platform.pathSeparator}tsm${Platform.isWindows ? '.exe' : ''}';
  }

  /// The browser host beside the service executable, where the service
  /// recognises it and the browsers' manifests name it (part-browser).
  String get browserHostExecutable => tomSecretsBrowserHostBeside(
    serviceExecutable,
    operatingSystem: Platform.operatingSystem,
  );

  @override
  Future<TomSecretsAttach> attach() async {
    final rt = runtime;
    final info = await rt.readInfo();
    final start = info?['start'];
    if (start is! int) {
      // A system install's service is set up by the administrator (`tsm
      // pair --system`): its bootstrap is in its own data folder.
      return systemUser != null ||
              await File(
                tomSecretsBootstrapPath(environment: environment),
              ).exists()
          ? const TomSecretsNoService()
          : const TomSecretsNotSetUp();
    }
    final keyring = await _keyring();
    Uint8List? stored;
    try {
      stored = await keyring?.keyOf(start);
    } on TomSecretStoreException {
      stored = null;
    }
    if (keyring == null || stored == null) {
      // A claim is offered (and the master password asked for) only for an
      // endpoint that is this user's service.
      try {
        await TomSecretsAdminClient.checkService(rt, trust: serviceTrust);
      } on TomSecretsAdminException catch (e) {
        if (e.kind == 'not_running') return const TomSecretsNoService();
        final refused = _refused(e);
        if (refused != null) return refused;
        rethrow;
      }
      return const TomSecretsClaimNeeded();
    }
    try {
      final client = await TomSecretsAdminClient.connect(
        rt,
        stored,
        client: tomSecretsAppClient,
        trust: serviceTrust,
      );
      _attachedStart = start;
      await _pruneOthers(keyring, start);
      return TomSecretsAttached(TomSecretsAdminClientChannel(client));
    } on TomSecretsAdminException catch (e) {
      if (e.kind == 'not_running') return const TomSecretsNoService();
      final refused = _refused(e);
      if (refused != null) return refused;
      // The key was revoked by a claim since: only a claim attaches.
      return const TomSecretsClaimNeeded();
    }
  }

  @override
  Future<TomSecretsAttach> start() async {
    if (systemUser case final user?) {
      // Nobody holds its admin key: the app claims it with the master
      // password, and its identity is compared by its words.
      return switch (await tomSecretsStartSystemService(user, runtime)) {
        TomSecretsStartFailed(:final code, :final message) =>
          TomSecretsServiceStartFailed('$code: $message'),
        _ => attach(),
      };
    }
    final bootstrap = tomSecretsBootstrapPath(environment: environment);
    if (!await File(bootstrap).exists()) return const TomSecretsNotSetUp();
    final exe = serviceExecutable;
    if (!await File(exe).exists()) {
      return TomSecretsCannotStart(
        texts.text(
          'serviceHost.noExecutableMessage.text',
          params: {'path': exe},
        ),
      );
    }
    final result = await tomSecretsStartService(
      executable: exe,
      bootstrap: bootstrap,
      environment: environment,
    );
    switch (result) {
      case TomSecretsStarted(:final adminKey, :final identity):
        final start = (await runtime.readInfo())?['start'];
        if (start is int) await _keep(start, adminKey);
        // First contact (protocol.md 6.1): the process this app started
        // said its identity key on its standard output; it is pinned, and
        // every connection from now on checks it.
        if (identity != null) {
          await pins.pin(
            identityTrust.host,
            runtime.directory,
            identity,
            TomSecretsPinSource.start,
          );
        }
        return attach();
      case TomSecretsAlreadyStarted() || TomSecretsStartedBySystem():
        return attach();
      case TomSecretsStartFailed(:final code, :final message):
        return TomSecretsServiceStartFailed('$code: $message');
    }
  }

  @override
  Future<TomSecretsAttach> claim(String password, {Uint8List? keyFile}) async {
    final rt = runtime;
    final start = (await rt.readInfo())?['start'];
    final (client, key) = await TomSecretsAdminClient.claim(
      rt,
      password: password,
      keyFile: keyFile,
      client: tomSecretsAppClient,
      trust: serviceTrust,
    );
    if (start is int) {
      _attachedStart = start;
      await _keep(start, key);
    }
    final claimed = TomSecretsAdminClientChannel(client);
    // The claiming connection has no bundle key (protocol.md 6.4): the OS
    // unlock's bundle and the quick unlock's PIN and token cannot cross it.
    // Attached again with the key just kept, the app uses a connection that
    // carries them (tsm_bug2); the claiming one is let go.
    TomSecretsAttach? again;
    try {
      again = start is int ? await attach() : null;
    } on TomSecretsAdminException {
      // The claim stands: the claiming connection goes on (no bundle key).
      again = null;
    }
    if (again is TomSecretsAttached) {
      await claimed.close();
      return again;
    }
    return TomSecretsAttached(claimed);
  }

  @override
  Future<TomSecretsFirstRun> firstRun() async {
    // The First run's secrets are the service's: held here in memory and
    // handed over once it runs (`keychain.take`), never kept by the app.
    final available = await _store() != null;
    return TomSecretsFirstRun(
      dataDirectory: tomSecretsDataDirectory(environment: environment),
      keychain: available
          ? TomSecretsStagedSecretStore(available: () async => true)
          : null,
    );
  }

  @override
  Future<void> serviceStopped() async {
    final start = _attachedStart;
    final keyring = await _keyring();
    if (start == null || keyring == null) return;
    _attachedStart = null;
    try {
      await keyring.forget(start);
    } on TomSecretStoreException {
      // A key left behind is removed by the next prune.
    }
  }

  /// The start of the service this host last attached to, or null.
  int? _attachedStart;

  /// The admin keys in the keychain, or null without one.
  Future<TomSecretsAdminKeyring?> _keyring() async {
    final keychain = await _store();
    if (keychain == null) return null;
    return TomSecretsAdminKeyring(
      read: keychain.read,
      write: keychain.write,
      delete: keychain.delete,
    );
  }

  /// Keeps [key] for the service started at [start] and removes the keys of
  /// services that are gone.
  Future<void> _keep(int start, Uint8List key) async {
    final keyring = await _keyring();
    if (keyring == null) return;
    try {
      await keyring.keep(start, key);
    } on TomSecretStoreException {
      // Without the keychain the next start claims again (DP-22).
      return;
    }
    await _pruneOthers(keyring, start);
  }

  Future<void> _pruneOthers(TomSecretsAdminKeyring keyring, int start) async {
    try {
      await keyring.pruneOthers(start);
    } on TomSecretStoreException {
      // Tried again the next time a key is kept or used.
    }
  }
}

/// The app's own service (protocol.md 6.7): the service executable the app
/// brings (or `TSM_SERVICE`), started as the app's child process, which
/// opens no endpoint and is administered over its standard input and output
/// alone. It ends with the app, or when the connection to it is closed.
final class TomSecretsInAppServiceHost
    implements TomSecretsServiceIdentityHost {
  /// The app's own service on [machine] (its environment, data directory,
  /// pins and First run).
  TomSecretsInAppServiceHost(this.machine);

  /// This machine's host: where the bootstrap, the executable and the pins
  /// are.
  final TomSecretsDesktopServiceHost machine;

  TomSecretsInAppService? _service;
  TomSecretsAdminChannel? _channel;

  /// The executable started: `TSM_SERVICE`, else the app's own.
  String get serviceExecutable =>
      machine.environment['TSM_SERVICE'] ??
      machine.distributionServiceExecutable;

  @override
  Future<TomSecretsAttach> attach() => start();

  @override
  Future<TomSecretsAttach> start() async {
    if (_channel case final channel?) return TomSecretsAttached(channel);
    final bootstrap = tomSecretsBootstrapPath(environment: machine.environment);
    if (!await File(bootstrap).exists()) return const TomSecretsNotSetUp();
    final exe = serviceExecutable;
    if (!await File(exe).exists()) {
      return TomSecretsCannotStart(
        machine.texts.text(
          'serviceHost.noExecutableMessage.text',
          params: {'path': exe},
        ),
      );
    }
    if (await machine.runtime.inAppRunning()) {
      return TomSecretsServiceStartFailed(
        machine.texts.text('serviceHost.inAppRunningMessage.text'),
      );
    }
    final started = await tomSecretsStartInAppService(
      executable: exe,
      bootstrap: bootstrap,
      crypto: const TomSecretsPqcIdentityCrypto(),
      environment: machine.environment,
      client: tomSecretsAppClient,
    );
    switch (started) {
      case TomSecretsInAppFailed(:final code, :final message):
        return TomSecretsServiceStartFailed(
          message.isEmpty ? code : '$code: $message',
        );
      case TomSecretsInAppStarted(:final service):
        // The process this app started named its key on its pipe: it is
        // this device's identity, which a service of its own on this
        // machine presents too.
        await machine.pins.pin(
          machine.identityTrust.host,
          machine.runtime.directory,
          service.identity,
          TomSecretsPinSource.start,
        );
        final channel = _InAppChannel(
          service,
          onClose: () {
            // Closed by the app (Settings' Change…, a start-up gate's way
            // back): the next attach starts the service anew, without
            // waiting for this process to have exited.
            if (identical(_service, service)) {
              _service = null;
              _channel = null;
            }
          },
        );
        _service = service;
        _channel = channel;
        unawaited(
          service.exitCode.then((_) {
            if (identical(_service, service)) {
              _service = null;
              _channel = null;
            }
          }),
        );
        return TomSecretsAttached(channel);
    }
  }

  @override
  Future<TomSecretsAttach> claim(String password, {Uint8List? keyFile}) =>
      // The app holds the admin key of the service it started.
      start();

  @override
  Future<TomSecretsFirstRun> firstRun() => machine.firstRun();

  @override
  Future<void> serviceStopped() async {
    _service = null;
    _channel = null;
  }

  @override
  Future<TomSecretsAttach> trustService(String words) => start();

  @override
  Future<TomSecretsAttach> forgetServicePin() => start();

  @override
  Future<void> pinDevices(List<Object?> devices) => machine.pinDevices(devices);

  /// Stops the app's own service (the app quits).
  Future<void> stop() async {
    final service = _service;
    _service = null;
    _channel = null;
    await service?.stop();
  }
}

/// The admin channel of the app's own service: closing it stops the
/// service, whose one channel it is.
final class _InAppChannel extends TomSecretsAdminClientChannel {
  _InAppChannel(this.service, {required this.onClose}) : super(service.admin);

  final TomSecretsInAppService service;

  /// Told when the app closes the channel, before the service stops.
  final void Function() onClose;

  @override
  Future<void> close() {
    onClose();
    return service.stop();
  }
}

/// The desktop's [TomSecretsServiceHosts]: the app's own service, this
/// machine's running one, and the remote services paired ([remotes],
/// protocol.md 6.9).
final class TomSecretsDesktopServiceHosts implements TomSecretsServiceHosts {
  /// The hosts on [machine].
  TomSecretsDesktopServiceHosts(this.machine, {this.remotes})
    : inApp = TomSecretsInAppServiceHost(machine);

  /// This machine's running service.
  final TomSecretsDesktopServiceHost machine;

  /// The app's own service.
  final TomSecretsInAppServiceHost inApp;

  @override
  final TomSecretsDesktopRemoteServices? remotes;

  final Map<String, TomSecretsRemoteServiceHost> _remoteHosts = {};

  @override
  TomSecretsServiceHost hostFor(TomSecretsServiceKind kind) {
    if (kind == TomSecretsServiceKind.inApp) return inApp;
    final id = kind.remoteId;
    final remotes = this.remotes;
    if (id == null || remotes == null) return machine;
    return _remoteHosts[id] ??= TomSecretsRemoteServiceHost(remotes, id);
  }

  @override
  List<TomSecretsServiceKind> get kinds => [
    // A Windows system install's service is another account's, with its
    // own setup: the user's app runs no service of its own beside it.
    if (machine.systemUser == null) TomSecretsServiceKind.inApp,
    TomSecretsServiceKind.local,
    for (final r in remotes?.services ?? const <TomSecretsRemoteService>[])
      r.kind,
  ];

  @override
  Future<bool> isSetUp() async =>
      machine.systemUser != null ||
      await File(
        tomSecretsBootstrapPath(environment: machine.environment),
      ).exists() ||
      await machine.runtime.readInfo() != null;
}

/// Runs a program: [executable] with [arguments] in [environment].
typedef TomSecretsProgramRunner =
    Future<ProcessResult> Function(
      String executable,
      List<String> arguments,
      Map<String, String> environment,
    );

Future<ProcessResult> _runProgram(
  String executable,
  List<String> arguments,
  Map<String, String> environment,
) => Process.run(executable, arguments, environment: environment);

/// The desktop's [TomSecretsServiceInstaller]: the `tsm install` and `tsm
/// uninstall` of the app's distribution, the app named in the
/// install record so the installed service admits it.
final class TomSecretsDesktopServiceInstaller
    implements TomSecretsServiceInstaller {
  /// The installer of [host]'s service; [appExecutable] (default the app's)
  /// is recorded as an admin, [run] runs `tsm` (tests hand in their own).
  TomSecretsDesktopServiceInstaller(
    this.host, {
    String? appExecutable,
    String? operatingSystem,
    TomSecretsProgramRunner run = _runProgram,
  }) : appExecutable = appExecutable ?? Platform.resolvedExecutable,
       operatingSystem = operatingSystem ?? Platform.operatingSystem,
       _run = run;

  /// The host whose service and environment are installed.
  final TomSecretsDesktopServiceHost host;

  /// The app recorded in the install.
  final String appExecutable;

  /// The OS (Windows: the service the app starts ends with its package).
  final String operatingSystem;

  final TomSecretsProgramRunner _run;

  bool get _packaged =>
      operatingSystem == 'windows' &&
      appExecutable.toLowerCase().contains(r'\windowsapps\');

  @override
  Future<TomSecretsServiceInstallState> state() async {
    final install = host.userInstall;
    return TomSecretsServiceInstallState(
      installed: install != null,
      directory: install?.directory,
      version: install == null || install.version.isEmpty
          ? null
          : install.version,
      endsWithApp: install == null && _packaged,
    );
  }

  /// Names this app in the install record when the service is installed
  /// and the record lacks it (the app moved, or another app installed it);
  /// the installed service admits it from its next start.
  void recordApp() {
    final install = host.userInstall;
    if (install == null || install.apps.contains(appExecutable)) return;
    try {
      install.withApp(appExecutable).writeRecord();
    } on FileSystemException {
      // Not writable: an app that is not named stays a claim's.
    }
  }

  Future<void> _tsm(List<String> arguments) async {
    final tsm = host.distributionTsmExecutable;
    if (!File(tsm).existsSync()) {
      throw TomSecretsServiceInstallException(
        host.texts.text('serviceHost.noTsmMessage.text', params: {'path': tsm}),
      );
    }
    final ProcessResult result;
    try {
      result = await _run(tsm, arguments, host.environment);
    } on ProcessException catch (e) {
      throw TomSecretsServiceInstallException('tsm: ${e.message}');
    }
    if (result.exitCode != 0) {
      final text = '${result.stderr}'.trim();
      throw TomSecretsServiceInstallException(
        text.isEmpty
            ? host.texts.text(
                'serviceHost.tsmExitedMessage.text',
                params: {'code': result.exitCode},
              )
            : text,
      );
    }
  }

  @override
  Future<TomSecretsServiceInstallState> install() async {
    await _tsm([
      'install',
      '--service',
      host.distributionServiceExecutable,
      '--app',
      appExecutable,
    ]);
    return state();
  }

  @override
  Future<TomSecretsServiceInstallState> uninstall() async {
    await _tsm(['uninstall']);
    return state();
  }
}

/// Whether [store] answers (the OS keychain over SSH may not).
Future<bool> tomSecretsKeychainAvailable(TomSecretStore store) async =>
    store is! TomSecretStoreAvailability ||
    await (store as TomSecretStoreAvailability).isAvailable();

/// The OS keychain's service name the app uses on Windows and Linux: the
/// product's for the user's own data directory, a name of its own for any
/// other (`TSM_DATA_DIR` of a test or a scratch installation), so those
/// never touch the user's items (tsm_do16b, [tomSecretsOsKeychainService]).
String tomSecretsDesktopKeychainService(Map<String, String> environment) {
  try {
    return tomSecretsOsKeychainService(
      dataDirectory: tomSecretsDataDirectory(environment: environment),
      environment: environment,
    );
  } on StateError {
    return tomSecretsKeychainService;
  }
}
