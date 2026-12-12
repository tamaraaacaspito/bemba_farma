'use strict';

const { origenesPermitidos } = require('../src/config/cors');

describe('origenesPermitidos', () => {
    test('en producción solo admite CloudFront y las URL configuradas', () => {
        const origenes = origenesPermitidos({
            NODE_ENV: 'production',
            CLOUDFRONT_DOMAIN: 'd123.cloudfront.net'
        });
        expect(origenes).toEqual(['https://d123.cloudfront.net']);
    });

    test('en producción incluye FRONTEND_URL y ECOMMERCE_URL si se definen', () => {
        const origenes = origenesPermitidos({
            NODE_ENV: 'production',
            FRONTEND_URL: 'http://10.0.0.5',
            ECOMMERCE_URL: 'http://10.0.0.5:8080'
        });
        expect(origenes).toEqual(['http://10.0.0.5', 'http://10.0.0.5:8080']);
    });

    test('fuera de producción admite los servidores locales de desarrollo', () => {
        const origenes = origenesPermitidos({ NODE_ENV: 'development' });
        expect(origenes).toEqual(expect.arrayContaining([
            'http://localhost:5173',
            'http://localhost:5174',
            'http://localhost:8080'
        ]));
    });
});
