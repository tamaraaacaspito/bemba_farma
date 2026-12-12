'use strict';

const ORIGENES_LOCALES = [
    'http://localhost:5173',
    'http://localhost:5174',
    'http://localhost:8080'
];

function origenesPermitidos(env = process.env) {
    const configurados = [
        env.CLOUDFRONT_DOMAIN ? `https://${env.CLOUDFRONT_DOMAIN}` : null,
        env.FRONTEND_URL,
        env.ECOMMERCE_URL
    ].filter(Boolean);

    const origenes = env.NODE_ENV === 'production'
        ? configurados
        : [...configurados, ...ORIGENES_LOCALES];

    return [...new Set(origenes)];
}

module.exports = { origenesPermitidos };
