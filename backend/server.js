'use strict';

require('dotenv').config();

const express = require('express');
const cors = require('cors');
const helmet = require('helmet');
const morgan = require('morgan');
const path = require('path');

const { conectarDB } = require('./src/config/db');
const { sincronizarModelos } = require('./src/models/index');
const { configurarSwagger } = require('./src/config/swagger');
const errorHandler = require('./src/middleware/errorHandler');
const { origenesPermitidos } = require('./src/config/cors');

const app = express();
const PORT = process.env.PORT || 8080;

app.use(helmet({
    contentSecurityPolicy: process.env.NODE_ENV === 'production' ? undefined : false,
    crossOriginEmbedderPolicy: false
}));

const allowedOrigins = origenesPermitidos();

app.use(cors({
    origin: (origin, callback) => {
        if (!origin || allowedOrigins.includes(origin)) {
            callback(null, true);
        } else {
            callback(new Error(`CORS bloqueado para origen: ${origin}`));
        }
    },
    methods: ['GET', 'POST', 'PUT', 'PATCH', 'DELETE', 'OPTIONS'],
    allowedHeaders: ['Content-Type', 'Authorization', 'Accept'],
    credentials: true
}));

if (process.env.NODE_ENV !== 'test') {
    app.use(morgan('dev'));
}

app.use(express.json({ limit: '10mb' }));
app.use(express.urlencoded({ extended: true, limit: '10mb' }));
app.use('/uploads', express.static(path.join(__dirname, 'uploads')));

app.get('/health', (_req, res) => {
    res.status(200).json({
        status: 'ok',
        service: 'APP-01',
        uptime: Math.floor(process.uptime()),
        timestamp: new Date().toISOString()
    });
});

app.use('/', require('./src/routes/v62.routes'));

if (process.env.NODE_ENV !== 'production') {
    configurarSwagger(app);
}

app.use((_req, res) => {
    res.status(404).json({
        error: 'Endpoint no encontrado',
        detalle: 'Consulta /docs en desarrollo para ver los endpoints disponibles',
        codigo: 404
    });
});

app.use(errorHandler);

async function iniciar() {
    try {
        await conectarDB();
        await sincronizarModelos();

        app.listen(PORT, '0.0.0.0', () => {
            console.log(`BembaFarma APP-01 escuchando en :${PORT} (${process.env.NODE_ENV || 'development'})`);
            console.log(`Health: http://localhost:${PORT}/health`);
        });
    } catch (error) {
        console.error('Error fatal al iniciar el servidor:', error);
        process.exit(1);
    }
}

iniciar();

module.exports = app;
