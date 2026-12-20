import 'package:flutter_test/flutter_test.dart';
import 'package:the_ingestor/widgets/profile/profile_logic.dart';

void main() {
  test('Guardar only for a real change of name or nickname', () {
    expect(profileDirty('Ana', 'Ani', 'Ana', 'Ani'), isFalse);
    expect(profileDirty(' Ana ', 'Ani', 'Ana', 'Ani'), isFalse);
    expect(profileDirty('Ana', '', 'Ana', 'Ani'), isTrue);
    expect(profileDirty('Ana B', 'Ani', 'Ana', 'Ani'), isTrue);
  });

  test('new password rules', () {
    PasswordProblem? check(String current, String next, [String? repeat]) =>
        passwordProblem(current: current, next: next, repeat: repeat ?? next);
    expect(check('', 'Abcdefg1'), PasswordProblem.missingCurrent);
    expect(check('old', 'Abc1'), PasswordProblem.short);
    expect(check('old', 'abcdefg1'), PasswordProblem.weak);
    expect(check('old', 'ABCDEFG1'), PasswordProblem.weak);
    expect(check('old', 'Abcdefgh'), PasswordProblem.weak);
    expect(check('old', 'Abcdefg1', 'Abcdefg2'), PasswordProblem.mismatch);
    expect(check('Abcdefg1', 'Abcdefg1'), PasswordProblem.same);
    expect(check('old', 'Abcdefg1'), isNull);
  });

  test('delete confirmation word', () {
    expect(deleteWordMatches(' eliminar ', 'ELIMINAR'), isTrue);
    expect(deleteWordMatches('delete', 'ELIMINAR'), isTrue);
    expect(deleteWordMatches('delete', 'DELETE'), isTrue);
    expect(deleteWordMatches('eliminar', 'DELETE'), isFalse);
    expect(deleteWordMatches('', 'ELIMINAR'), isFalse);
  });
}
