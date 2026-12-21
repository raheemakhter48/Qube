const test = require('node:test');
const assert = require('node:assert/strict');
const { matchRecording } = require('../dist/matching.js');

const recording = { title: 'Silver Sky', artist: 'Mira Lake', durationSeconds: 180 };

test('an exact normalized ISRC wins over a title match', () => {
  const target = { ...recording, isrc: 'GB-ABC-26-12345' };
  const sameRecording = { ...recording, title: 'Silver Sky 2026', isrc: 'GBABC2612345' };
  assert.equal(matchRecording(target, [recording, sameRecording]), sameRecording);
});

test('live, cover, remix and wrong-duration alternatives are declined', () => {
  assert.equal(matchRecording(recording, [
    { ...recording, title: 'Silver Sky (Live)' },
    { ...recording, title: 'Silver Sky [Cover]' },
    { ...recording, title: 'Silver Sky - Remix' },
    { ...recording, durationSeconds: 214 },
  ]), null);
});

test('close spellings can match when artist and duration corroborate', () => {
  const candidate = { ...recording, title: 'Silvr Sky' };
  assert.equal(matchRecording(recording, [candidate]), candidate);
});

test('ambiguous title matches do not select an arbitrary recording', () => {
  assert.equal(matchRecording(recording, [
    { ...recording, album: 'Edition One' },
    { ...recording, album: 'Edition Two' },
  ]), null);
});
