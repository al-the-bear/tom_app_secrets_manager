import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tom_secrets_build/tom_secrets_build.dart';

void main() {
  test('the sets, platforms and themes: a list, else the default', () {
    expect(secretsGoldenList({}, secretsGoldenSetsVariable, ['a', 'b']), [
      'a',
      'b',
    ]);
    expect(
      secretsGoldenList(
        {secretsGoldenSetsVariable: ' mobile , '},
        secretsGoldenSetsVariable,
        ['a'],
      ),
      ['mobile'],
    );
  });

  test('the iOS simulators: slug=name pairs, else the default', () {
    expect(secretsGoldenIosDevicesOf({}), secretsGoldenIosDevices);
    expect(
      secretsGoldenIosDevicesOf({
        secretsGoldenIosDevicesVariable:
            'iphone=iPhone 17 Pro;ipad=iPad Pro 13-inch (M5)',
      }),
      {'iphone': 'iPhone 17 Pro', 'ipad': 'iPad Pro 13-inch (M5)'},
    );
  });

  test('the compare folder: named, else a dated one in ztmp', () {
    expect(secretsGoldenOut({secretsGoldenOutVariable: '/x/y'}, '/w'), '/x/y');
    expect(
      secretsGoldenOut({}, '/w', now: DateTime(2027, 1, 2, 3, 4)),
      p.join('/w', 'ztmp', 'compare_baseline_270102_0304'),
    );
  });
}
