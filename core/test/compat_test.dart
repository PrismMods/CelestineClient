import 'dart:io';

import 'package:cmm_core/cmm_core.dart';
import 'package:test/test.dart';

void main() {
  test('historical build labels preserve the original version and omit absent revisions', () {
    expect(gameLabel(const Build('a', '1.0', 0, 'public')), '1.0');
    expect(gameLabel(const Build('b', '1.5.1.1', 42, 'public')), '1.5.1.1 r42');
  });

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
    const over = CompatResult([(0, 0)], '15800211', 9, 0);
    expect(adviceFor(c, over, const InstalledBuild(buildId: '15800211', branch: 'public')), isA<Fits>());
    final a = adviceFor(c, over, alphaNow);
    expect(a, isA<SwitchBranch>());
    expect((a as SwitchBranch).branch, 'public');
  });

  test('adviceFor_olderBuildOfOwnBranch_isUpdateGame', () {
    // Their own branch's current build fits: they only need Steam's update, even where public fits too.
    const older = InstalledBuild(buildId: '15900000', branch: 'alpha');
    for (final fits in [
      [(3, 3)],
      [(0, 1), (3, 3)],
    ]) {
      final a = adviceFor(c, CompatResult(fits, '16010530', 9, 0), older);
      expect(a, isA<UpdateGame>());
      expect((a as UpdateGame).build.id, '16010530');
    }
  });

  test('adviceFor_branchOfAnotherMajorVersion_isWait', () {
    // Game v2 and v3 take different loaders: switching between them would leave the player without one.
    final both = ModCompat(const [Build('1', '2.9.8', 130, 'old'), Build('2', '3.4.0', 150, 'public')],
        const {'old': '1', 'public': '2'}, const {});
    final a = adviceFor(both, const CompatResult([(0, 0)], '1', 9, 0), const InstalledBuild(buildId: '2', branch: 'public'));
    expect(a, isA<WaitForUpdate>());
  });
}
