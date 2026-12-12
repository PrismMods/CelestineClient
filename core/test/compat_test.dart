import 'dart:io';

import 'package:amm_core/amm_core.dart';
import 'package:test/test.dart';

void main() {
  final c = ModCompat.parse(File('test/fixtures/mod-compat.sample.json').readAsStringSync());
  const alphaNow = InstalledBuild(buildId: '16010530', branch: 'alpha');

  test('result_byModVariantVersion', () {
    expect(c.result('TUFHelper', 'default', '3.2.0')!.recommended, '15800211');
    expect(c.result('tufhelper', 'default', '3.2.0'), isNotNull, reason: 'ids match in any case');
    expect(c.result('TUFHelper', 'default', '9.9.9'), isNull);
    expect(c.result('TUFHelper', 'melon', '3.2.0'), isNull);
  });

  test('adviceFor_installedFits_isFits', () {
    expect(adviceFor(c, c.result('AdofaiTweaks', 'default', '2.6.0')!, alphaNow), isA<Fits>());
  });

  test('adviceFor_otherBranchCurrentFits_isSwitch', () {
    final a = adviceFor(c, c.result('TUFHelper', 'default', '3.2.0')!, alphaNow);
    expect(a, isA<SwitchBranch>());
    a as SwitchBranch;
    expect(a.branch, 'public');
    expect(buildLabel(a.build), '3.3.2 r140 (public)');
  });

  test('adviceFor_noCurrentFits_isWait', () {
    final a = adviceFor(c, c.result('XPerfect', 'default', '3.0.0')!, alphaNow);
    expect(a, isA<WaitForUpdate>());
    expect(buildLabel((a as WaitForUpdate).build), '3.2.0 r130 (public)');
  });

  test('adviceFor_unknownInstalledBuild_isNone', () {
    // Review Focus 2: the game updated after the last index run.
    final newer = const InstalledBuild(buildId: '99999999', branch: 'alpha');
    expect(adviceFor(c, c.result('XPerfect', 'default', '3.0.0')!, newer), isA<NoAdvice>());
  });

  test('adviceFor_nullRecommended_isNone', () {
    expect(adviceFor(c, c.result('Reflecty', 'default', '1.0.0')!, alphaNow), isA<NoAdvice>());
  });

  test('parse_garbled_throwsFormatException', () {
    expect(() => ModCompat.parse('{"builds": 3}'), throwsFormatException);
  });

  test('adviceFor_overrideBuild_fits', () {
    // Review I2: mods.json's hand-written recommendation names a build the scan didn't fit.
    const over = CompatResult([(0, 0)], '15800211', 9, 0, []);
    expect(adviceFor(c, over, const InstalledBuild(buildId: '15800211', branch: 'public')), isA<Fits>());
    final a = adviceFor(c, over, alphaNow);
    expect(a, isA<SwitchBranch>());
    expect((a as SwitchBranch).branch, 'public');
  });
}
