// The unattended start of a service that unlocks the primary, with the
// master password kept as a systemd credential sealed to a TPM 2.0
// (`--with-key=tpm2`; the tsm user guide, tsm start › Unattended start),
// checked in two throwaway Ubuntu 24.04 VMs (QEMU), each with a software
// TPM 2.0 of its own (swtpm, the TCG reference implementation). A D4rt step
// script of this package's pipeline `tpm2-check`, run by a person, never
// scheduled, not a stage of the CI (it needs QEMU, swtpm and a hardware
// hypervisor: macOS on Apple silicon, or Linux with KVM):
//
//     buildkit -p SECBUILD :pipeline tpm2-check -- <work directory>
//
// This is the host half: the downloads, the two machines, their TPMs, the
// boots and the copies. What runs inside the machines is the bash of
// tool/sealed_credential_tpm2_guest.sh, copied to /home/ubuntu/check.sh and
// run one phase at a time as root; its PASS / FAIL lines are counted here.
//
// The work directory (relative to this package's folder, or absolute) keeps
// the downloads (the Ubuntu cloud image, the Dart SDK for the guest) and the
// run's machines; the machines and TPM states are deleted at the end, the
// downloads kept for the next run. The log is
// `<work directory>/sealed_credential_tpm2_check.log`. Machine A is set up as
// the guide says and booted three times: the first start, a reboot, and a
// power cycle (QEMU and the TPM stopped and started again, the TPM's state
// kept). Machine B gets the sealed file copied over and cannot open it. The
// guide seals to the TPM alone (`--tpm2-pcrs=`), which tsm doctor reports;
// between the reboot and the power cycle PCR 7 is extended on A: systemd's
// default seal, which binds it (a tsm doctor finding), no longer opens,
// while the guide's seal still opens and the unit starts. Last, the demo
// user, the unit, the sealed file and the system install are removed and
// nothing of them may be left. With TSM_TPM2_KEEP set, a failed run leaves
// the machines running for a look (it prints how to reach them; stop QEMU
// and swtpm by hand afterwards). TSM_MANAGER_REPO and TSM_CLIENTS_REPO name
// the other two repositories (default: as the workspace lays them out);
// QEMU_FIRMWARE_DIR the firmware (default: QEMU's share/qemu). Demo data
// only; nothing leaves the machines but the sealed demo file, which the
// check carries from machine A to machine B. Fails (the step red) when a
// check fails or the run cannot start.
import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:tom_aibuild_base/scripting.dart';

int passed = 0;
int failed = 0;
IOSink? logSink;
StepContext? context;
String runDir = '';
List<String> sshOptions = [];

/// A line to the run's output and to the log.
void say(String text) {
  context!.log(text);
  logSink?.writeln(text);
}

/// Runs [executable] in the run folder; answers its result.
Future<ProcessResult> sh(
  String executable,
  List<String> args, {
  Map<String, String>? environment,
}) => Process.run(
  executable,
  args,
  workingDirectory: runDir,
  environment: environment,
);

/// Runs [executable] and throws with its output when it fails.
Future<void> must(String what, String executable, List<String> args) async {
  final r = await sh(executable, args);
  if (r.exitCode != 0) {
    throw StateError('$what failed (exit ${r.exitCode}): ${r.stderr}');
  }
}

/// The path of [tool] on the PATH, or null.
Future<String?> which(String tool) async {
  final r = await Process.run('sh', ['-c', 'command -v "\$1"', 'which', tool]);
  final out = '${r.stdout}'.trim();
  return r.exitCode == 0 && out.isNotEmpty ? out : null;
}

int portOf(String vm) => vm == 'a' ? 2422 : 2423;

/// A command in [vm] as `ubuntu`, over SSH; answers its result.
Future<ProcessResult> on(String vm, String command) => sh('ssh', [
  ...sshOptions,
  '-p',
  '${portOf(vm)}',
  'ubuntu@127.0.0.1',
  command,
]);

/// Copies [from] into [vm] at [to].
Future<void> copyTo(String vm, String from, String to) => must('scp', 'scp', [
  '-q',
  ...sshOptions,
  '-P',
  '${portOf(vm)}',
  from,
  'ubuntu@127.0.0.1:$to',
]);

/// The phase of the guest script in [vm] as root; its lines counted.
Future<void> guest(String vm, String phase, [String argument = '']) async {
  // Its errors in its output, in order, as the log shows them.
  final r = await on(
    vm,
    "sudo bash /home/ubuntu/check.sh $phase '$argument' 2>&1",
  );
  final out = '${r.stdout}${r.stderr}';
  for (final line in out.split('\n')) {
    if (line.isEmpty) continue;
    say(line);
    if (line.startsWith('PASS: ')) passed++;
    if (line.startsWith('FAIL: ')) failed++;
  }
}

Future<bool> waitSsh(String vm) async {
  for (var i = 0; i < 120; i++) {
    if ((await on(vm, 'true')).exitCode == 0) return true;
    await Future<void>.delayed(const Duration(seconds: 5));
  }
  say('FAIL: machine $vm answers on SSH');
  failed++;
  return false;
}

String pidOf(String file) {
  final f = File(p.join(runDir, file));
  return f.existsSync() ? f.readAsStringSync().trim() : '';
}

Future<bool> alive(String pid) async =>
    pid.isNotEmpty && (await sh('kill', ['-0', pid])).exitCode == 0;

/// Shut [vm] down and wait for QEMU and its TPM to end.
Future<void> powerOff(String vm) async {
  await on(vm, 'sudo systemctl poweroff');
  final qemu = pidOf('qemu-$vm.pid');
  for (var i = 0; i < 60 && await alive(qemu); i++) {
    await Future<void>.delayed(const Duration(seconds: 2));
  }
  if (qemu.isNotEmpty) await sh('kill', [qemu]);
  final tpm = pidOf('swtpm-$vm.pid');
  for (var i = 0; i < 10 && await alive(tpm); i++) {
    await Future<void>.delayed(const Duration(seconds: 1));
  }
  if (tpm.isNotEmpty) await sh('kill', [tpm]);
  final socket = File(p.join(runDir, 'tpm-$vm.sock'));
  if (socket.existsSync()) socket.deleteSync();
}

/// The settings of this host: QEMU's binary, machine, TPM device, firmware
/// and the guest's Dart architecture.
class Host {
  Host(this.arch, this.accel);
  final String arch;
  final String accel;
  bool get arm => arch == 'arm64';
  String get qemu => arm ? 'qemu-system-aarch64' : 'qemu-system-x86_64';
  String get machine => arm ? 'virt' : 'q35';
  // No physical-presence interface: Arm has none, and its small RAM region
  // is refused by HVF, whose pages are 16 KiB.
  String get tpmDevice => arm ? 'tpm-tis-device,ppi=off' : 'tpm-tis';
  String get code => arm ? 'edk2-aarch64-code.fd' : 'edk2-x86_64-code.fd';
  String get vars => arm ? 'edk2-arm-vars.fd' : 'edk2-i386-vars.fd';
  String get dartArch => arm ? 'arm64' : 'x64';
}

/// Its TPM (state kept across boots) and QEMU for [vm].
Future<void> boot(Host host, String firmware, String vm, int memory) async {
  Directory(p.join(runDir, 'tpm-$vm')).createSync(recursive: true);
  // Relative socket paths: a unix socket's path is short (104 bytes on macOS).
  await must('swtpm', 'swtpm', [
    'socket',
    '--tpm2',
    '--tpmstate',
    'dir=tpm-$vm',
    '--ctrl',
    'type=unixio,path=tpm-$vm.sock',
    '--log',
    'file=swtpm-$vm.log',
    '--pid',
    'file=swtpm-$vm.pid',
    '--daemon',
  ]);
  await must('QEMU', host.qemu, [
    '-M',
    host.machine,
    '-accel',
    host.accel,
    '-cpu',
    'host',
    '-smp',
    '4',
    '-m',
    '$memory',
    '-display',
    'none',
    '-drive',
    'if=pflash,format=raw,readonly=on,file=${p.join(firmware, host.code)}',
    '-drive',
    'if=pflash,format=raw,file=vars-$vm.fd',
    '-drive',
    'if=virtio,format=qcow2,file=disk-$vm.qcow2',
    '-drive',
    'if=virtio,format=raw,readonly=on,file=seed-$vm.iso',
    '-nic',
    'user,model=virtio-net-pci,hostfwd=tcp:127.0.0.1:${portOf(vm)}-:22',
    '-chardev',
    'socket,id=chrtpm,path=tpm-$vm.sock',
    '-tpmdev',
    'emulator,id=tpm0,chardev=chrtpm',
    '-device',
    '${host.tpmDevice},tpmdev=tpm0',
    '-serial',
    'file:console-$vm.log',
    '-pidfile',
    'qemu-$vm.pid',
    '-daemonize',
  ]);
}

/// The cloud-init seed of [vm], a volume named cidata.
Future<void> seed(String vm, String publicKey) async {
  final dir = Directory(p.join(runDir, 'seed-$vm'))..createSync();
  File(p.join(dir.path, 'meta-data')).writeAsStringSync(
    'instance-id: tpmcheck-$vm\nlocal-hostname: tpmcheck-$vm\n',
  );
  File(p.join(dir.path, 'user-data')).writeAsStringSync(
    '#cloud-config\n'
    'users:\n'
    '  - name: ubuntu\n'
    '    sudo: ALL=(ALL) NOPASSWD:ALL\n'
    '    shell: /bin/bash\n'
    '    ssh_authorized_keys: [$publicKey]\n',
  );
  if (await which('hdiutil') != null) {
    await must('hdiutil', 'hdiutil', [
      'makehybrid',
      '-quiet',
      '-iso',
      '-joliet',
      '-default-volume-name',
      'cidata',
      '-o',
      'seed-$vm.iso',
      'seed-$vm',
    ]);
  } else if (await which('cloud-localds') != null) {
    await must('cloud-localds', 'cloud-localds', [
      'seed-$vm.iso',
      'seed-$vm/user-data',
      'seed-$vm/meta-data',
    ]);
  } else {
    await must('genisoimage', 'genisoimage', [
      '-quiet',
      '-output',
      'seed-$vm.iso',
      '-volid',
      'cidata',
      '-joliet',
      '-rock',
      'seed-$vm',
    ]);
  }
}

/// The other two repositories: TSM_MANAGER_REPO and TSM_CLIENTS_REPO, else
/// beside tom_secrets_build's repository, or as the workspace lays them out.
List<String> repositories(String build) {
  var manager = Platform.environment['TSM_MANAGER_REPO'] ?? '';
  var clients = Platform.environment['TSM_CLIENTS_REPO'] ?? '';
  for (final base in [
    p.normalize(p.join(build, '..', '..')),
    p.normalize(p.join(build, '..', '..', 'tom_ai')),
  ]) {
    final m = p.join(base, 'secrets_manager');
    final cl = p.join(base, 'secrets_clients');
    if (manager.isEmpty &&
        Directory(p.join(m, 'tom_secrets_service')).existsSync()) {
      manager = m;
    }
    if (clients.isEmpty &&
        Directory(p.join(cl, 'clients', 'dart', 'tsm')).existsSync()) {
      clients = cl;
    }
  }
  if (manager.isEmpty || clients.isEmpty) {
    throw StateError(
      'the tom_secrets_manager and tom_secrets_clients clones are not found '
      '(TSM_MANAGER_REPO, TSM_CLIENTS_REPO)',
    );
  }
  return [manager, clients];
}

/// The host's architecture and accelerator.
Future<Host> hostOf() async {
  final machine = '${(await Process.run('uname', ['-m'])).stdout}'.trim();
  final os = Platform.operatingSystem;
  if (os == 'macos' && machine == 'arm64') return Host('arm64', 'hvf');
  if (os == 'linux' && machine == 'aarch64') return Host('arm64', 'kvm');
  if (os == 'linux' && machine == 'x86_64') return Host('amd64', 'kvm');
  throw StateError('unsupported host $os/$machine');
}

/// Downloads [url] to [file] in [work] unless it is there.
Future<void> download(String work, String file, String url, String what) async {
  if (File(p.join(work, file)).existsSync()) return;
  final r = await Process.run('curl', [
    '-fsSL',
    '-o',
    file,
    url,
  ], workingDirectory: work);
  if (r.exitCode != 0) throw StateError('FAIL: $what');
}

/// Shuts down (unless a failed run keeps the machines), reports, and throws
/// when a check failed.
Future<void> finish(String work) async {
  if (failed > 0 && Platform.environment['TSM_TPM2_KEEP'] != null) {
    say(
      '== $passed passed, $failed failed; the machines keep running '
      '(TSM_TPM2_KEEP):',
    );
    say(
      '   ssh -i ${p.join(runDir, 'key')} -p 2422 ubuntu@127.0.0.1 '
      '(B: 2423)',
    );
    throw StateError('$failed check(s) failed');
  }
  say('== shutting down');
  await powerOff('a');
  await powerOff('b');
  Directory(runDir).deleteSync(recursive: true);
  say('== $passed passed, $failed failed');
  if (failed > 0 || passed == 0) {
    throw StateError('$failed check(s) failed, $passed passed');
  }
}

Future<void> step(StepContext c) async {
  context = c;
  if (c.args.length != 1) {
    throw ArgumentError(
      'usage: buildkit -p SECBUILD :pipeline tpm2-check -- <work directory>',
    );
  }
  final build = c.folder;
  final guestScript = p.join(build, 'tool', 'sealed_credential_tpm2_guest.sh');
  final work = p.normalize(p.absolute(build, c.args.first));
  Directory(work).createSync(recursive: true);
  logSink = File(p.join(work, 'sealed_credential_tpm2_check.log')).openWrite();
  try {
    await run(c, build, guestScript, work);
  } finally {
    await logSink!.close();
    logSink = null;
  }
}

Future<void> run(
  StepContext c,
  String build,
  String guestScript,
  String work,
) async {
  final repos = repositories(build);
  final manager = repos[0];
  final clients = repos[1];
  final host = await hostOf();
  for (final tool in [host.qemu, 'qemu-img', 'swtpm', 'ssh', 'ssh-keygen', 'curl']) {
    if (await which(tool) == null) throw StateError('$tool is not on the PATH');
  }
  final qemuPath = (await which(host.qemu))!;
  final firmware = Platform.environment['QEMU_FIRMWARE_DIR'] ??
      p.normalize(p.join(p.dirname(qemuPath), '..', 'share', 'qemu'));
  if (!File(p.join(firmware, host.code)).existsSync()) {
    throw StateError('no ${host.code} in $firmware (QEMU_FIRMWARE_DIR)');
  }

  say('== downloads');
  final image = 'noble-server-cloudimg-${host.arch}.img';
  await download(
    work,
    image,
    'https://cloud-images.ubuntu.com/noble/current/$image',
    'the Ubuntu image',
  );
  final dartOut = await Process.run('dart', ['--version']);
  final dartVersion = RegExp(r'SDK version: ([0-9.]+)')
      .firstMatch('${dartOut.stdout}${dartOut.stderr}')!
      .group(1)!;
  final dartZip = 'dartsdk-$dartVersion-linux-${host.dartArch}.zip';
  await download(
    work,
    dartZip,
    'https://storage.googleapis.com/dart-archive/channels/stable/release/'
        '$dartVersion/sdk/dartsdk-linux-${host.dartArch}-release.zip',
    'the Dart SDK',
  );

  runDir = p.join(work, 'run');
  final rd = Directory(runDir);
  if (rd.existsSync()) rd.deleteSync(recursive: true);
  rd.createSync();
  await must('ssh-keygen', 'ssh-keygen', [
    '-q',
    '-t',
    'ed25519',
    '-N',
    '',
    '-f',
    'key',
  ]);
  sshOptions = [
    '-i',
    'key',
    '-o',
    'StrictHostKeyChecking=no',
    '-o',
    'UserKnownHostsFile=/dev/null',
    '-o',
    'LogLevel=ERROR',
    '-o',
    'ConnectTimeout=5',
  ];
  final publicKey = File(p.join(runDir, 'key.pub')).readAsStringSync().trim();

  say('== two machines, each with a TPM 2.0 of its own');
  for (final vm in ['a', 'b']) {
    await must('qemu-img', 'qemu-img', [
      'create',
      '-q',
      '-f',
      'qcow2',
      '-F',
      'qcow2',
      '-b',
      p.join(work, image),
      'disk-$vm.qcow2',
      '20G',
    ]);
    File(p.join(firmware, host.vars)).copySync(p.join(runDir, 'vars-$vm.fd'));
    await seed(vm, publicKey);
  }
  await boot(host, firmware, 'a', 6144);
  await boot(host, firmware, 'b', 2048);
  if (!await waitSsh('a') || !await waitSsh('b')) return finish(work);
  await on('a', 'cloud-init status --wait >/dev/null');
  await on('b', 'cloud-init status --wait >/dev/null');

  say('== the sources from the working tree');
  const excludes =
      '--exclude=.dart_tool --exclude=build --exclude=testlog';
  final tar = await sh('sh', [
    '-c',
    'mkdir -p src/manager src/clients && '
        'tar -C "\$1" $excludes -cf - tom_secrets_service tom_secrets_core '
        'tom_secrets_age | tar -C src/manager -xf - && '
        'tar -C "\$2/clients/dart" $excludes -cf - tom_secrets_client tsm '
        '| tar -C src/clients -xf - && '
        'tar -C src -cf src.tar manager clients',
    'sources',
    manager,
    clients,
  ], environment: {'COPYFILE_DISABLE': '1'});
  if (tar.exitCode != 0) throw StateError('the sources: ${tar.stderr}');
  await copyTo('a', 'src.tar', '/home/ubuntu/src.tar');
  await copyTo('a', p.join(work, dartZip), '/home/ubuntu/dartsdk.zip');
  for (final vm in ['a', 'b']) {
    await copyTo(vm, guestScript, '/home/ubuntu/check.sh');
  }

  say('== machine A: step 1, the build and a demo user');
  await guest('a', 'guest-setup');
  say('== machine B: the TPM libraries');
  await guest('b', 'guest-setup', 'tpm-only');
  if (failed > 0) return finish(work);

  say('== machine A: steps 2 to 4');
  await guest('a', 'guest-seal');
  if (failed > 0) return finish(work);

  say('== machine A: a reboot');
  await on('a', 'sudo systemctl reboot');
  await Future<void>.delayed(const Duration(seconds: 10));
  if (!await waitSsh('a')) return finish(work);
  await guest('a', 'guest-boot', 'after a reboot');

  say('== the sealed file carried to machine B');
  // Copied through this machine with scp: A's copy readable by ubuntu for
  // the copy, removed again from A, this machine and B's home.
  await on(
    'a',
    'sudo install -m 600 -o ubuntu /etc/tsm/tsm-master.cred '
        '/home/ubuntu/moved.cred',
  );
  await must('scp from A', 'scp', [
    '-q',
    ...sshOptions,
    '-P',
    '2422',
    'ubuntu@127.0.0.1:/home/ubuntu/moved.cred',
    'moved.cred',
  ]);
  await on('a', 'rm -f /home/ubuntu/moved.cred');
  await copyTo('b', 'moved.cred', '/home/ubuntu/tsm-master.cred');
  File(p.join(runDir, 'moved.cred')).deleteSync();
  await on(
    'b',
    'sudo mv /home/ubuntu/tsm-master.cred /root/tsm-master.cred',
  );
  await guest('b', 'guest-refuse');

  say('== machine A: a PCR changed');
  await guest('a', 'guest-pcr');

  say(
    '== machine A: a power cycle (QEMU and the TPM stopped; the TPM\'s '
    'state kept)',
  );
  await powerOff('a');
  await boot(host, firmware, 'a', 6144);
  if (!await waitSsh('a')) return finish(work);
  await guest('a', 'guest-boot', 'after a power cycle');

  say('== machine A: the demo removed');
  await guest('a', 'guest-cleanup');
  await finish(work);
}
