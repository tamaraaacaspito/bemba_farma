'use strict';

const jwt = require('jsonwebtoken');
const { JWT_SECRET } = require('../config/auth');

const autenticarClienteWeb = (req, res, next) => {
    const authHeader = req.headers.authorization;
    if (!authHeader || !authHeader.startsWith('Bearer ')) {
        return res.status(401).json({ error: 'Token de sesion no proporcionado.' });
    }

    try {
        const token = authHeader.split(' ')[1];
        const decoded = jwt.verify(token, JWT_SECRET);

        if (decoded.tipo !== 'cliente_web') {
            return res.status(403).json({ error: 'Acceso restringido al portal de clientes.' });
        }

        req.clienteWeb = decoded;
        next();
    } catch {
        return res.status(401).json({ error: 'Sesion invalida o expirada.' });
    }
};

module.exports = { autenticarClienteWeb };
