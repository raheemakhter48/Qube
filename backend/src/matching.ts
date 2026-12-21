export interface Recording {
  title: string;
  artist: string;
  durationSeconds?: number;
  album?: string;
  year?: number;
  isrc?: string;
}

export function normalize(value: string) {
  return value.normalize('NFKC').toLowerCase()
    .replace(/[^\p{L}\p{N}]+/gu, ' ').trim();
}

function words(value: string) {
  return new Set(normalize(value).split(' ').filter(Boolean));
}

function versions(title: string) {
  const qualifiers = [...title.matchAll(/\(([^)]*)\)|\[([^\]]*)\]/g)]
    .map((match) => match[1] ?? match[2]).join(' ');
  const suffix = title.split(/\s[-–]\s/).slice(1).join(' ');
  const flags = [
    'live', 'cover', 'remix', 'remaster', 'acoustic', 'instrumental',
    'sped up', 'slowed', 'demo', 'karaoke', 'radio edit', 'lofi',
    'unplugged', 'mashup', 'reprise',
  ];
  const text = ' ' + normalize(qualifiers + ' ' + suffix) + ' ';
  return flags.filter((flag) => text.includes(' ' + flag + ' ')).join(',');
}

function spellingSimilarity(first: string, second: string) {
  const a = [...normalize(first)];
  const b = [...normalize(second)];
  if (!a.length || !b.length) return 0;
  let costs = Array.from({ length: b.length + 1 }, (_, index) => index);
  for (let i = 0; i < a.length; i++) {
    const next = [i + 1];
    for (let j = 0; j < b.length; j++) {
      next.push(Math.min(next[j] + 1, costs[j + 1] + 1,
        costs[j] + (a[i] === b[j] ? 0 : 1)));
    }
    costs = next;
  }
  return 1 - costs[b.length] / Math.max(a.length, b.length);
}

function similarity(first: string, second: string) {
  const a = words(first);
  const b = words(second);
  if (!a.size || !b.size) return 0;
  let shared = 0;
  for (const word of a) if (b.has(word)) shared++;
  return Math.max(2 * shared / (a.size + b.size), spellingSimilarity(first, second));
}

export type MatchStatus = 'matched' | 'ambiguous' | 'unavailable';

export interface ScoredCandidate<T extends Recording> {
  track: T;
  score: number;
}

export interface MatchEvaluation<T extends Recording> {
  status: MatchStatus;
  selected: T | null;
  candidates: ScoredCandidate<T>[];
}

export function scoreRecording<T extends Recording>(target: Recording, candidate: T): number {
  if (versions(target.title) !== versions(candidate.title)) return 0;
  const cleanIsrc = (id: string) => id.toUpperCase().replace(/[^A-Z0-9]/g, '');
  if (target.isrc && candidate.isrc) {
    const id = cleanIsrc(target.isrc);
    if (id.length === 12) return id === cleanIsrc(candidate.isrc) ? 2 : 0;
  }
  if (!target.durationSeconds || !candidate.durationSeconds) return 0;
  const delta = Math.abs(target.durationSeconds - candidate.durationSeconds);
  if (delta > 8) return 0;
  const title = similarity(target.title, candidate.title);
  const artist = similarity(target.artist, candidate.artist);
  if (title < 0.85 || artist < 0.75) return 0;
  const hasAlbum = Boolean(target.album && candidate.album);
  const hasYear = Boolean(target.year && candidate.year);
  const album = hasAlbum ? similarity(target.album!, candidate.album!) : 0;
  const year = hasYear && target.year === candidate.year ? 1 : 0;
  const weight = 0.85 + (hasAlbum ? 0.10 : 0) + (hasYear ? 0.05 : 0);
  return (0.4 * title + 0.3 * artist + 0.15 * (1 - delta / 16) +
    0.10 * album + 0.05 * year) / weight;
}

export function evaluateRecordingMatch<T extends Recording>(
  target: Recording,
  candidates: T[],
): MatchEvaluation<T> {
  const ranked = candidates
    .map((track) => ({ track, score: scoreRecording(target, track) }))
    .filter((entry) => entry.score >= 0.65)
    .sort((a, b) => b.score - a.score);

  const [first, second] = ranked;
  if (!first) {
    return { status: 'unavailable', selected: null, candidates: [] };
  }
  const isAmbiguous = first.score < 0.88 ||
    Boolean(second && first.score < 2 && first.score - second.score < 0.04);
  if (isAmbiguous) {
    return { status: 'ambiguous', selected: null, candidates: ranked.slice(0, 8) };
  }
  return { status: 'matched', selected: first.track, candidates: ranked.slice(0, 8) };
}

export function matchRecording<T extends Recording>(target: Recording, candidates: T[]) {
  return evaluateRecordingMatch(target, candidates).selected;
}
