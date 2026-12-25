/// Masks offensive words with *** before a chat message is sent, and in
/// messages shown on screen (App Store Guideline 1.2). Same list as the
/// server's config/moderation.php; whole words, case-insensitive.
class ContentFilter {
  ContentFilter._();

  static const _words = [
    'fuck', 'fucking', 'fucker', 'motherfucker', 'shit', 'bullshit', 'bitch', 'bastard',
    'asshole', 'dick', 'cunt', 'pussy', 'whore', 'slut', 'nigger', 'nigga', 'faggot',
    'retard', 'wanker', 'twat',
  ];

  static final _pattern = RegExp(
    '(?<![\\p{L}\\p{N}])(${_words.map(RegExp.escape).join('|')})(?![\\p{L}\\p{N}])',
    caseSensitive: false,
    unicode: true,
  );

  static String clean(String text) =>
      text.replaceAllMapped(_pattern, (m) => '*' * m[1]!.length);
}
