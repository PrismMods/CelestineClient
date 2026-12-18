import 'package:cmm_core/cmm_core.dart';
import 'package:test/test.dart';

void main() {
  test('only the bundled CourseMod beta gets an exception', () {
    expect(Awc.allows('CourseMod', '0.3.0-beta.2'), isTrue);
    expect(Awc.allows('coursemod', 'v0.3.0-beta.2'), isTrue);
    expect(Awc.allows('CourseMod', '0.3.0-beta.3'), isFalse);
    expect(Awc.allows('RainingKeys', '0.3.0-beta.2'), isFalse);
    expect(Awc.allows('CourseMod', null), isFalse);
  });

  test('AWC published floors and unrestricted Multiplay', () {
    expect(Awc.allows('Multiplay', null), isTrue);
    for (final (id, min, older) in [
      ('CourseMod', '0.3.0', '0.3.0-beta.1'),
      ('AWCSubmissionHelper', '1.0.2', '1.0.1'),
      ('AdofaiTweaks', '2.9.3', '2.9.2'),
      ('KeyboardChatterBlocker', '0.1.3', '0.1.2'),
      ('RainingKeys', '0.5.0', '0.4.99'),
    ]) {
      expect(Awc.allows(id, min), isTrue);
      expect(Awc.allows(id, older), isFalse);
      expect(Awc.allows(id, null), isFalse);
    }
    expect(Awc.allows('adofaitweaks', 'v2.10.0'), isTrue);
    expect(Awc.allows('CelestineHelper', '1.0.0'), isFalse);
    expect(Awc.allows('RainingKeysExtra', '1.0.0'), isFalse);
  });
}
