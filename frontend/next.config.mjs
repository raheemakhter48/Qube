import { apiOrigin } from './config.js';

const api = new URL(apiOrigin);

if (api.protocol !== 'https:' && !(api.protocol === 'http:' && api.hostname === '127.0.0.1')) {
  throw new Error('Set QUBE_API_ORIGIN to the HTTPS Qube API origin.');
}

export default {
  async headers() {
    return [{
      source: '/:path*',
      headers: [
        {
          key: 'Content-Security-Policy',
          value: `base-uri 'none'; object-src 'none'; frame-ancestors 'none'; form-action 'none'; img-src 'self' https: data:; media-src https:; connect-src 'self' ${api.origin} https://accounts.spotify.com`,
        },
        { key: 'Referrer-Policy', value: 'no-referrer' },
        { key: 'X-Content-Type-Options', value: 'nosniff' },
      ],
    }];
  },
};
