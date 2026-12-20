/// The Perfil tab's pure rules (tested on the VM).

/// Guardar is about name and nickname only; spaces around them don't count.
bool profileDirty(String name, String nickname, String savedName,
        String savedNickname) =>
    name.trim() != savedName.trim() ||
    nickname.trim() != savedNickname.trim();

enum PasswordProblem { missingCurrent, short, weak, mismatch, same }

/// Same rules as sign-up and the reset screen: 8+, lower, upper, digit.
PasswordProblem? passwordProblem(
    {required String current, required String next, required String repeat}) {
  if (current.isEmpty) return PasswordProblem.missingCurrent;
  if (next.length < 8) return PasswordProblem.short;
  if (!RegExp(r'[a-z]').hasMatch(next) ||
      !RegExp(r'[A-Z]').hasMatch(next) ||
      !RegExp(r'\d').hasMatch(next)) {
    return PasswordProblem.weak;
  }
  if (next != repeat) return PasswordProblem.mismatch;
  if (next == current) return PasswordProblem.same;
  return null;
}

/// The typed confirmation: this language's word, or DELETE.
bool deleteWordMatches(String typed, String word) =>
    {word.toUpperCase(), 'DELETE'}.contains(typed.trim().toUpperCase());
