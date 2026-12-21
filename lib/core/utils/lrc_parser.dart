/// A single timestamped lyric line from an `.lrc` file.
class LyricLine {
  const LyricLine({
    required this.timestamp,
    required this.text,
  });

  final Duration timestamp;
  final String text;
}

/// Parses standard LRC formatted strings (e.g. `[01:23.45]Line text`) into a
/// sorted list of [LyricLine] objects.
class LrcParser {
  LrcParser._();

  static final RegExp _lineRegex = RegExp(
    r'\[(\d{1,3}):(\d{2})(?:\.(\d{1,3}))?\](.*)',
  );

  static List<LyricLine> parse(String lrcContent) {
    if (lrcContent.trim().isEmpty) return const [];

    final lines = <LyricLine>[];
    for (final rawLine in lrcContent.split(RegExp(r'\r?\n'))) {
      final matches = _lineRegex.allMatches(rawLine);
      if (matches.isEmpty) continue;

      // Support multi-timestamp lines like [00:10.00][01:20.00]Chorus
      final lastMatch = matches.last;
      final lyricText = (lastMatch.group(4) ?? '').trim();
      if (lyricText.isEmpty) continue;

      for (final match in matches) {
        final minutes = int.tryParse(match.group(1) ?? '0') ?? 0;
        final seconds = int.tryParse(match.group(2) ?? '0') ?? 0;
        final fracRaw = match.group(3) ?? '0';
        final millis = switch (fracRaw.length) {
          1 => (int.tryParse(fracRaw) ?? 0) * 100,
          2 => (int.tryParse(fracRaw) ?? 0) * 10,
          _ => int.tryParse(fracRaw.substring(0, 3)) ?? 0,
        };

        lines.add(
          LyricLine(
            timestamp: Duration(
              minutes: minutes,
              seconds: seconds,
              milliseconds: millis,
            ),
            text: lyricText,
          ),
        );
      }
    }

    lines.sort((a, b) => a.timestamp.compareTo(b.timestamp));
    return lines;
  }

  /// Returns the index of the currently active lyric line for [position],
  /// or `-1` if [position] is before the first timestamp.
  static int activeIndexForPosition(
    List<LyricLine> lines,
    Duration position,
  ) {
    if (lines.isEmpty) return -1;
    int low = 0;
    int high = lines.length - 1;
    int result = -1;

    while (low <= high) {
      final mid = (low + high) >> 1;
      if (lines[mid].timestamp <= position) {
        result = mid;
        low = mid + 1;
      } else {
        high = mid - 1;
      }
    }
    return result;
  }
}
