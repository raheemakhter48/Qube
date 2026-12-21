const encoder = new TextEncoder();
const decoder = new TextDecoder();
const decode = (value) => Uint8Array.from(atob(value), (char) => char.charCodeAt(0));

function encode(bytes) {
  let binary = '';
  for (let offset = 0; offset < bytes.length; offset += 8192) {
    binary += String.fromCharCode(...bytes.subarray(offset, offset + 8192));
  }
  return btoa(binary);
}

export async function openVault(passphrase, envelope) {
  if (envelope && envelope.version !== 1) throw new Error('This library needs a newer Qube player.');
  const salt = envelope ? decode(envelope.salt) : crypto.getRandomValues(new Uint8Array(16));
  const material = await crypto.subtle.importKey('raw', encoder.encode(passphrase), 'PBKDF2', false, ['deriveKey']);
  const key = await crypto.subtle.deriveKey(
    { name: 'PBKDF2', hash: 'SHA-256', salt, iterations: 600000 },
    material, { name: 'AES-GCM', length: 256 }, false, ['encrypt', 'decrypt'],
  );
  let tracks = [];
  if (envelope) {
    try {
      const plain = await crypto.subtle.decrypt(
        { name: 'AES-GCM', iv: decode(envelope.iv) }, key, decode(envelope.ciphertext),
      );
      tracks = JSON.parse(decoder.decode(plain));
      if (!Array.isArray(tracks) || tracks.some((track) =>
        typeof track?.title !== 'string' || typeof track.artist !== 'string' ||
        (track.id !== undefined && typeof track.id !== 'string'))) throw new Error();
    } catch {
      throw new Error('Could not unlock this library. Check the passphrase.');
    }
  }
  return { key, salt, tracks };
}

export async function sealVault(vault, tracks) {
  const plain = encoder.encode(JSON.stringify(tracks));
  if (plain.length > 179984) throw new Error('These songs exceed the web library size limit.');
  const iv = crypto.getRandomValues(new Uint8Array(12));
  const ciphertext = await crypto.subtle.encrypt({ name: 'AES-GCM', iv }, vault.key, plain);
  return { version: 1, salt: encode(vault.salt), iv: encode(iv), ciphertext: encode(new Uint8Array(ciphertext)) };
}
