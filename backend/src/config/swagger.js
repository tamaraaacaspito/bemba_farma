'use strict';

const swaggerJsdoc = require('swagger-jsdoc');
const swaggerUi = require('swagger-ui-express');
const path = require('path');

const opciones = {
    definition: {
        openapi: '3.0.0',
        info: {
            title: 'Droguería EKA — API REST',
            version: '1.0.0',
            description: 'Sistema de Gestión de Inventarios para Droguería EKA S.A.C. · Tesis SENATI 2026',
            contact: {
                name: 'Equipo EKA · Deniss Figueroa / Tamara Solano',
                email: 'admin@drogueria-eka.com'
            }
        },
        servers: [
            { url: 'http://localhost:8080', description: 'Desarrollo local (APP-01)' },
            { url: 'https://api.bembafarma.com.pe', description: 'Producción (API Gateway)' }
        ],
        components: {
            securitySchemes: {
                BearerAuth: {
                    type: 'http',
                    scheme: 'bearer',
                    bearerFormat: 'JWT',
                    description: 'Pega el access token de Cognito (SDK regional)'
                }
            }
        },
        security: [{ BearerAuth: [] }]
    },
    apis: [
        path.join(__dirname, '../routes/*.js'),
        path.join(__dirname, '../controllers/*.js')
    ]
};

const spec = swaggerJsdoc(opciones);

function configurarSwagger(app) {
    app.use('/docs', swaggerUi.serve, swaggerUi.setup(spec, {
        customSiteTitle: 'BembaFarma APP-01 API',
        swaggerOptions: { persistAuthorization: true }
    }));

    app.get('/docs.json', (_req, res) => res.json(spec));

    console.log('📄 Swagger UI disponible en http://localhost:8080/docs');
}

module.exports = { configurarSwagger };
