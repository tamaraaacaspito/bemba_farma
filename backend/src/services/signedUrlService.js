'use strict';

const crypto = require('crypto');

const DEFAULT_TTL_SECONDS = 300;

function construirUrlDescargaFirmada(s3Key, { scope = 'gestion', ttlSeconds = DEFAULT_TTL_SECONDS } = {}) {
    const cleanKey = String(s3Key || '').replace(/^\/+/, '');
    if (!cleanKey) {
        throw new Error('La clave del documento es requerida para generar descarga firmada.');
    }

    const expiresAt = Math.floor(Date.now() / 1000) + ttlSeconds;
    const cfDomain = process.env.CLOUDFRONT_DOMAIN;
    const keyPairId = process.env.CLOUDFRONT_KEY_PAIR_ID || 'local-dev-key';
    const base = cfDomain
        ? `https://${cfDomain}/docs/${scope}/${cleanKey}`
        : `https://s3.local/${process.env.S3_DOCS_BUCKET || 'bembafarma-docs'}/${cleanKey}`;

    const signature = crypto
        .createHmac('sha256', process.env.JWT_SECRET || 'bembafarma-signing-fallback')
        .update(`${base}:${expiresAt}`)
        .digest('base64url');

    return {
        url: `${base}?Expires=${expiresAt}&Key-Pair-Id=${encodeURIComponent(keyPairId)}&Signature=${signature}`,
        expires_at: new Date(expiresAt * 1000).toISOString(),
        ttl_seconds: ttlSeconds,
        s3_key: cleanKey
    };
}

module.exports = { construirUrlDescargaFirmada };
