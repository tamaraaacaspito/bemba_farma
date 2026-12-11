'use strict';

process.env.NODE_ENV = 'test';
process.env.JWT_SECRET = process.env.JWT_SECRET || 'test-secret';
process.env.DB_PASSWORD = process.env.DB_PASSWORD || 'test';
process.env.DB_IAM_AUTH = 'false';
process.env.DB_SSL = 'false';

const express = require('express');
const request = require('supertest');

const app = express();
app.use(express.json());
app.use('/api', require('../src/routes/v62.routes'));

const rutasProtegidas = [
    ['get', '/api/clientes/perfil'],
    ['post', '/api/clientes/pedidos'],
    ['get', '/api/clientes/pedidos'],
    ['post', '/api/clientes/pedidos/1/cancelacion'],
    ['get', '/api/clientes/carrito'],
    ['post', '/api/clientes/carrito'],
    ['delete', '/api/clientes/carrito/1'],
    ['post', '/api/clientes/reservas'],
    ['post', '/api/clientes/cotizaciones'],
    ['post', '/api/clientes/pagos'],
    ['get', '/api/clientes/delivery/1'],
    ['get', '/api/clientes/documentos/1/descarga'],

    ['get', '/api/gestion/kardex'],
    ['post', '/api/gestion/inventario/ajustes'],
    ['get', '/api/gestion/pedidos'],
    ['post', '/api/gestion/pedidos/1/preparacion'],
    ['patch', '/api/gestion/delivery/1/estado'],
    ['get', '/api/gestion/delivery/asignadas'],
    ['get', '/api/gestion/delivery/1'],
    ['put', '/api/gestion/delivery/1/asignacion'],
    ['post', '/api/gestion/delivery/1/otp/solicitar'],
    ['post', '/api/gestion/delivery/1/otp/verificar'],

    ['post', '/api/gestion/ventas'],
    ['post', '/api/gestion/ventas/1/devolucion'],
    ['post', '/api/gestion/cajas/apertura'],
    ['post', '/api/gestion/cajas/1/cierre'],

    ['get', '/api/gestion/compras'],
    ['post', '/api/gestion/compras'],
    ['post', '/api/gestion/compras/1/recepcion'],
    ['post', '/api/gestion/compras/1/aprobacion'],
    ['post', '/api/gestion/compras/1/cancelacion'],

    ['get', '/api/gestion/proveedores'],
    ['post', '/api/gestion/proveedores'],
    ['patch', '/api/gestion/proveedores/1'],

    ['get', '/api/gestion/productos'],
    ['get', '/api/gestion/productos/1'],
    ['get', '/api/gestion/productos/1/lotes'],
    ['get', '/api/gestion/productos/catalogo'],
    ['post', '/api/gestion/productos'],
    ['patch', '/api/gestion/productos/1'],
    ['put', '/api/gestion/productos/1/precio'],
    ['put', '/api/gestion/productos/1/ficha'],

    ['post', '/api/gestion/pagos/1/reembolso'],
    ['get', '/api/gestion/guias-remision'],
    ['post', '/api/gestion/guias-remision'],
    ['get', '/api/gestion/reportes'],
    ['get', '/api/gestion/documentos/1/descarga'],
    ['get', '/api/gestion/fiscal/1'],
    ['post', '/api/gestion/fiscal/1/correccion'],

    ['get', '/api/gestion/sucursales'],
    ['post', '/api/gestion/sucursales'],
    ['patch', '/api/gestion/sucursales/1'],
    ['get', '/api/gestion/usuarios'],
    ['post', '/api/gestion/usuarios'],
    ['patch', '/api/gestion/usuarios/1'],
    ['get', '/api/gestion/roles'],
    ['post', '/api/gestion/roles'],
    ['patch', '/api/gestion/roles/1']
];

describe('Contrato de rutas V6 frente al diagrama F01-F40', () => {
    test.each(rutasProtegidas)('%s %s existe y exige autenticación', async (metodo, ruta) => {
        const res = await request(app)[metodo](ruta);
        expect(res.status).toBe(401);
    });
});
