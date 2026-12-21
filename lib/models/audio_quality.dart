enum AudioQuality {
  dataSaver('Data saver', 48),
  standard('Standard', 96),
  high('High', 160),
  best('Best available', 320);

  const AudioQuality(this.label, this.targetKbps);

  final String label;
  final int targetKbps;

  int compareBitrates(int first, int second) {
    if (first == second) return 0;
    if (first <= 0) return 1;
    if (second <= 0) return -1;
    if (this == best) return second.compareTo(first);
    final firstFits = first <= targetKbps;
    final secondFits = second <= targetKbps;
    if (firstFits != secondFits) return firstFits ? -1 : 1;
    return firstFits ? second.compareTo(first) : first.compareTo(second);
  }
}
