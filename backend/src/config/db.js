'use strict';

const { Sequelize } = require('sequelize');
const { Signer } = require('@aws-sdk/rds-signer');
require('dotenv').config();

const {
    DB_HOST,
    DB_SERVER,
    DB_NAME = 'bembafarma',
    DB_USER = 'bemba_app',
    DB_PASSWORD,
    DB_PORT = '5432',
    DB_REGION = process.env.AWS_REGION || 'us-east-1',
    DB_IAM_AUTH = 'false',
    DB_SSL = 'false',
    DB_SSL_REJECT_UNAUTHORIZED = 'false',
    NODE_ENV = 'development'
} = process.env;

const host = DB_HOST || DB_SERVER || 'localhost';
const port = parseInt(DB_PORT, 10);
const useIam = String(DB_IAM_AUTH).toLowerCase() === 'true';
const useSsl = String(DB_SSL).toLowerCase() === 'true' || useIam;

if (!useIam && !DB_PASSWORD) {
    throw new Error('DB_PASSWORD no esta definida. Configurala en .env o activa DB_IAM_AUTH=true.');
}

const signer = useIam
    ? new Signer({
        region: DB_REGION,
        hostname: host,
        port,
        username: DB_USER
    })
    : null;

const sequelize = new Sequelize(DB_NAME, DB_USER, DB_PASSWORD, {
    host,
    port,
    dialect: 'postgres',

    dialectOptions: useSsl
        ? {
            ssl: {
                require: true,
                rejectUnauthorized: String(DB_SSL_REJECT_UNAUTHORIZED).toLowerCase() === 'true'
            }
        }
        : {},

    pool: {
        max: 2,
        min: 0,
        acquire: 2000,
        idle: 60000
    },

    logging: NODE_ENV === 'development'
        ? (msg) => console.log(`[SQL] ${msg}`)
        : false,

    define: {
        timestamps: false,
        underscored: false,
        freezeTableName: true
    },

    hooks: {
        beforeConnect: async (config) => {
            if (useIam) {
                config.password = await signer.getAuthToken();
            }
        }
    }
});

async function conectarDB() {
    try {
        await sequelize.authenticate();
        console.log(`Conexion a PostgreSQL establecida -> ${DB_NAME} (${NODE_ENV})`);
    } catch (error) {
        console.error('No se pudo conectar a PostgreSQL:', error.message);
        process.exit(1);
    }
}

module.exports = { sequelize, conectarDB };
