function parseRows(text) {
  const rows = [];
  let row = [];
  let field = '';
  let quoted = false;
  let closed = false;
  for (let index = 0; index < text.length; index++) {
    const char = text[index];
    if (quoted) {
      if (char !== '"') field += char;
      else if (text[index + 1] === '"') {
        field += '"';
        index++;
      } else {
        quoted = false;
        closed = true;
      }
    } else if (char === ',' || char === '\r' || char === '\n') {
      row.push(field.trim());
      field = '';
      closed = false;
      if (char !== ',') {
        if (row.some(Boolean)) rows.push(row);
        row = [];
        if (char === '\r' && text[index + 1] === '\n') index++;
      }
    } else if (char === '"' && !field && !closed) quoted = true;
    else if (char === '"' || closed) throw new Error('Invalid CSV quoting.');
    else field += char;
  }
  if (quoted) throw new Error('The CSV has an unclosed quoted field.');
  row.push(field.trim());
  if (row.some(Boolean)) rows.push(row);
  return rows;
}

export function readLikedSongs(text) {
  const [header = [], ...rows] = parseRows(text.replace(/^\uFEFF/, ''));
  const names = header.map((value) => value.toLowerCase().replace(/[^a-z0-9]/g, ''));
  const title = names.findIndex((value) => [
    'title', 'name', 'track', 'trackname', 'tracktitle', 'song', 'songname', 'songtitle',
  ].includes(value));
  const artist = names.findIndex((value) => [
    'artist', 'artists', 'artistname', 'artistnames', 'trackartist', 'trackartists', 'performer',
  ].includes(value));
  if (title < 0 || artist < 0) throw new Error('The CSV needs track title and artist columns.');
  const duration = names.findIndex((value) => ['durationms', 'trackdurationms'].includes(value));
  const album = names.findIndex((value) => ['album', 'albumname', 'albumtitle'].includes(value));
  const isrc = names.indexOf('isrc');
  const tracks = rows.map((row) => {
    const durationMs = Number(row[duration]);
    const code = row[isrc]?.toUpperCase().replace(/[^A-Z0-9]/g, '');
    return {
      title: row[title], artist: row[artist],
      ...(Number.isFinite(durationMs) && durationMs > 0 ? { durationSeconds: durationMs / 1000 } : {}),
      ...(row[album] ? { album: row[album] } : {}),
      ...(code?.length === 12 ? { isrc: code } : {}),
    };
  })
    .filter((track) => track.title && track.artist);
  if (!tracks.length) throw new Error('No rows have both a title and an artist.');
  return { tracks, skipped: rows.length - tracks.length };
}
