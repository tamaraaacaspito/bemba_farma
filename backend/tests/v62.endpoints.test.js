'use strict';

process.env.NODE_ENV = 'test';
process.env.JWT_SECRET = process.env.JWT_SECRET || 'test-secret';
process.env.DB_PASSWORD = process.env.DB_PASSWORD || 'test';
process.env.DB_IAM_AUTH = 'false';
process.env.DB_SSL = 'false';

const crypto = require('crypto');
const fs = require('fs');
const path = require('path');
const jwt = require('jsonwebtoken');
const express = require('express');
const request = require('supertest');

const models = require('../src/models');
const v62Routes = require('../src/routes/v62.routes');

const app = express();
app.use(express.json());
app.use('/api', v62Routes);
app.use((err, _req, res, _next) => {
    res.status(500).json({ error: err.message });
});

const clienteToken = jwt.sign(
    { id: 10, tipo: 'cliente_web', email: 'cliente@test.pe', nombre: 'Ana Perez' },
    process.env.JWT_SECRET
);
const adminToken = jwt.sign(
    { id: 1, rol: 'ADMIN', email: 'admin@bembafarma.pe' },
    process.env.JWT_SECRET
);

const mockTx = () => ({
    LOCK: { UPDATE: 'UPDATE' },
    commit: jest.fn().mockResolvedValue(undefined),
    rollback: jest.fn().mockResolvedValue(undefined)
});

describe('Endpoints V6 implementados (sin 501 en v62.routes.js)', () => {
    afterEach(() => {
        jest.restoreAllMocks();
    });

    test('v62.routes.js no contiene rutas 501 noImplementado', () => {
        const src = fs.readFileSync(path.join(__dirname, '../src/routes/v62.routes.js'), 'utf8');
        expect(src).not.toMatch(/noImplementado/);
        expect(src).not.toMatch(/status\(501\)/);
    });

    test('F03-F05 carrito: consulta, agrega y elimina items del cliente', async () => {
        jest.spyOn(models.CarritoItem, 'findAll').mockResolvedValue([
            { id: 1, producto_id: 5, cantidad: 2, Producto: { id: 5, codigo: 'P5', nombre: 'Alcohol', precio_unitario: 12.5, stock_actual: 20 } }
        ]);
        const getRes = await request(app)
            .get('/api/clientes/carrito')
            .set('Authorization', `Bearer ${clienteToken}`);
        expect(getRes.status).toBe(200);
        expect(getRes.body.total).toBe(25);

        jest.spyOn(models.Producto, 'findOne').mockResolvedValue({ id: 5, stock_actual: 10, estado: true });
        jest.spyOn(models.CarritoItem, 'findOne').mockResolvedValue(null);
        jest.spyOn(models.CarritoItem, 'create').mockResolvedValue({ id: 2, cliente_web_id: 10, producto_id: 5, cantidad: 3 });

        const postRes = await request(app)
            .post('/api/clientes/carrito')
            .set('Authorization', `Bearer ${clienteToken}`)
            .send({ producto_id: 5, cantidad: 3 });
        expect(postRes.status).toBe(201);

        const destroyMock = jest.fn().mockResolvedValue(undefined);
        jest.spyOn(models.CarritoItem, 'findOne').mockResolvedValue({ id: 2, destroy: destroyMock });
        const delRes = await request(app)
            .delete('/api/clientes/carrito/2')
            .set('Authorization', `Bearer ${clienteToken}`);
        expect(delRes.status).toBe(200);
        expect(destroyMock).toHaveBeenCalled();
    });

    test('F06 reserva stock atomicamente y F11 crea intento de pago idempotente', async () => {
        const tx = mockTx();
        jest.spyOn(models.sequelize, 'transaction').mockResolvedValue(tx);
        const prodUpdate = jest.fn().mockResolvedValue(undefined);
        jest.spyOn(models.Producto, 'findByPk').mockResolvedValue({
            id: 5, nombre: 'Alcohol', estado: true, stock_actual: 10, update: prodUpdate
        });
        jest.spyOn(models.ReservaStock, 'create').mockResolvedValue({
            id: 77, pedido_id: 30, producto_id: 5, cantidad: 2, estado: 'ACTIVA'
        });

        const resReserva = await request(app)
            .post('/api/clientes/reservas')
            .set('Authorization', `Bearer ${clienteToken}`)
            .send({ pedido_id: 30, items: [{ producto_id: 5, cantidad: 2 }] });
        expect(resReserva.status).toBe(201);
        expect(prodUpdate).toHaveBeenCalledWith({ stock_actual: 8 }, { transaction: tx });
        expect(tx.commit).toHaveBeenCalled();

        jest.spyOn(models.PagoIntento, 'findOne').mockResolvedValue(null);
        jest.spyOn(models.PagoIntento, 'create').mockResolvedValue({
            id: 90, pedido_id: 30, monto: 50, moneda: 'PEN', estado: 'PENDIENTE'
        });
        const resPago = await request(app)
            .post('/api/clientes/pagos')
            .set('Authorization', `Bearer ${clienteToken}`)
            .send({ pedido_id: 30, monto: 50 });
        expect(resPago.status).toBe(201);
    });

    test('F09 cotizacion, F15 cliente, F20 descarga cliente y F26 cancelacion verifican ownership', async () => {
        jest.spyOn(models.Producto, 'findOne').mockResolvedValue({
            id: 5, codigo: 'P5', nombre: 'Alcohol', precio_unitario: 15, estado: true
        });
        jest.spyOn(models.PedidoWeb, 'create').mockResolvedValue({ id: 44, estado: 'NUEVO' });
        const cotRes = await request(app)
            .post('/api/clientes/cotizaciones')
            .set('Authorization', `Bearer ${clienteToken}`)
            .send({ items: [{ producto_id: 5, cantidad: 2 }] });
        expect(cotRes.status).toBe(201);
        expect(cotRes.body.total).toBe(30);

        jest.spyOn(models.Entrega, 'findByPk').mockResolvedValue({
            id: 8, cliente_web_id: 10, estado: 'EN_RUTA', otp_hash: 'secreto-hash'
        });
        const trackRes = await request(app)
            .get('/api/clientes/delivery/8')
            .set('Authorization', `Bearer ${clienteToken}`);
        expect(trackRes.status).toBe(200);
        expect(trackRes.body.data.otp_hash).toBeUndefined();

        jest.spyOn(models.DocumentoFiscal, 'findByPk').mockResolvedValue({
            id: 3, pedido_id: 44, s3_pdf_key: 'comprobantes/B001-1.pdf'
        });
        jest.spyOn(models.PedidoWeb, 'findByPk').mockResolvedValue({ id: 44, cliente_web_id: 10 });
        const dlRes = await request(app)
            .get('/api/clientes/documentos/3/descarga')
            .set('Authorization', `Bearer ${clienteToken}`);
        expect(dlRes.status).toBe(200);
        expect(dlRes.body.data.url).toContain('Signature=');

        const tx = mockTx();
        jest.spyOn(models.sequelize, 'transaction').mockResolvedValue(tx);
        jest.spyOn(models.PedidoWeb, 'findByPk').mockResolvedValue({ id: 44, cliente_web_id: 999, estado: 'NUEVO' });
        const forbiddenCancel = await request(app)
            .post('/api/clientes/pedidos/44/cancelacion')
            .set('Authorization', `Bearer ${clienteToken}`);
        expect(forbiddenCancel.status).toBe(403);
    });

    test('F15-F17 y F35-F36 delivery: exige GRE para EN_RUTA, no filtra OTP y verifica codigo', async () => {
        jest.spyOn(models.Entrega, 'findAll').mockResolvedValue([{ id: 1, estado: 'ASIGNADA', otp_hash: 'no-exponer' }]);
        const listRes = await request(app)
            .get('/api/gestion/delivery/asignadas')
            .set('Authorization', `Bearer ${adminToken}`);
        expect(listRes.status).toBe(200);
        expect(listRes.body.data[0].otp_hash).toBeUndefined();

        jest.spyOn(models.Entrega, 'findByPk').mockResolvedValue({
            id: 1, requiere_gre: true, gre_aceptada: false, estado: 'ASIGNADA', otp_verificado: false
        });
        const blockedRoute = await request(app)
            .patch('/api/gestion/delivery/1/estado')
            .set('Authorization', `Bearer ${adminToken}`)
            .send({ estado: 'EN_RUTA' });
        expect(blockedRoute.status).toBe(409);

        const entregaUpdate = jest.fn().mockResolvedValue(undefined);
        jest.spyOn(models.Entrega, 'findByPk').mockResolvedValue({
            id: 1, estado: 'EN_RUTA', destinatario_contacto: 'dest@test.pe', update: entregaUpdate
        });
        const outboxCreate = jest.spyOn(models.OutboxEvento, 'create').mockResolvedValue({ id: 1 });
        const reqOtp = await request(app)
            .post('/api/gestion/delivery/1/otp/solicitar')
            .set('Authorization', `Bearer ${adminToken}`)
            .send({});
        expect(reqOtp.status).toBe(202);
        expect(JSON.stringify(reqOtp.body)).not.toMatch(/\b\d{6}\b/);
        expect(outboxCreate).toHaveBeenCalled();

        const validHash = crypto.createHash('sha256').update('1:654321').digest('hex');
        const verifyUpdate = jest.fn().mockResolvedValue(undefined);
        jest.spyOn(models.Entrega, 'findByPk').mockResolvedValue({
            id: 1,
            estado: 'EN_RUTA',
            otp_hash: validHash,
            otp_expira_en: new Date(Date.now() + 60000),
            otp_intentos: 0,
            otp_verificado: false,
            evidencia_s3_key: null,
            update: verifyUpdate
        });
        const verifyRes = await request(app)
            .post('/api/gestion/delivery/1/otp/verificar')
            .set('Authorization', `Bearer ${adminToken}`)
            .send({ otp: '654321', evidencia_s3_key: 'evidencias/e1.jpg' });
        expect(verifyRes.status).toBe(200);
        expect(verifyUpdate).toHaveBeenCalledWith(expect.objectContaining({ otp_verificado: true, estado: 'ENTREGADO' }));
    });

    test('F10, F28-F30 POS/caja y F14/F32/F33 compras', async () => {
        jest.spyOn(models.CajaSesion, 'findOne').mockResolvedValue(null);
        jest.spyOn(models.CajaSesion, 'create').mockResolvedValue({ id: 3, estado: 'ABIERTA', monto_inicial: 100 });
        const openRes = await request(app)
            .post('/api/gestion/cajas/apertura')
            .set('Authorization', `Bearer ${adminToken}`)
            .send({ monto_inicial: 100 });
        expect(openRes.status).toBe(201);

        const closeUpdate = jest.fn().mockResolvedValue(undefined);
        jest.spyOn(models.CajaSesion, 'findByPk').mockResolvedValue({
            id: 3, estado: 'ABIERTA', monto_esperado: 150, update: closeUpdate
        });
        const closeRes = await request(app)
            .post('/api/gestion/cajas/3/cierre')
            .set('Authorization', `Bearer ${adminToken}`)
            .send({ monto_cierre: 150 });
        expect(closeRes.status).toBe(200);

        const ordenUpdate = jest.fn().mockResolvedValue(undefined);
        jest.spyOn(models.OrdenCompra, 'findByPk').mockResolvedValue({ id: 9, estado_id: 1, update: ordenUpdate });
        const aprRes = await request(app)
            .post('/api/gestion/compras/9/aprobacion')
            .set('Authorization', `Bearer ${adminToken}`);
        expect(aprRes.status).toBe(200);
        expect(ordenUpdate).toHaveBeenCalledWith({ estado_id: 2 });
    });

    test('F12 reembolso respeta saldo reembolsable; F22/F23/F37/F39/F40 operan correctamente', async () => {
        const tx = mockTx();
        jest.spyOn(models.sequelize, 'transaction').mockResolvedValue(tx);
        jest.spyOn(models.PagoIntento, 'findByPk').mockResolvedValue({ id: 5, pedido_id: 12, monto: 100, estado: 'APROBADO' });
        jest.spyOn(models.Reembolso, 'findAll').mockResolvedValue([{ monto: 70, estado: 'COMPLETADO' }]);
        const overRefund = await request(app)
            .post('/api/gestion/pagos/5/reembolso')
            .set('Authorization', `Bearer ${adminToken}`)
            .send({ monto: 40, motivo: 'DEVOLUCION_AUTORIZADA' });
        expect(overRefund.status).toBe(409);

        const precioUpdate = jest.fn().mockResolvedValue(undefined);
        jest.spyOn(models.Producto, 'findByPk').mockResolvedValue({ id: 5, codigo: 'P5', update: precioUpdate });
        const priceRes = await request(app)
            .put('/api/gestion/productos/5/precio')
            .set('Authorization', `Bearer ${adminToken}`)
            .send({ precio_unitario: 19.9 });
        expect(priceRes.status).toBe(200);

        jest.spyOn(models.Documento, 'create').mockResolvedValue({ id: 11, blob_url: 'fichas/p5.pdf' });
        const fichaRes = await request(app)
            .put('/api/gestion/productos/5/ficha')
            .set('Authorization', `Bearer ${adminToken}`)
            .send({ ficha_s3_key: 'fichas/p5.pdf' });
        expect(fichaRes.status).toBe(200);

        jest.spyOn(models.Sucursal, 'findAll').mockResolvedValue([{ id: 1, codigo: 'LIM01', nombre: 'Lima Centro' }]);
        const sucRes = await request(app)
            .get('/api/gestion/sucursales')
            .set('Authorization', `Bearer ${adminToken}`);
        expect(sucRes.status).toBe(200);

        jest.spyOn(models.Rol, 'findAll').mockResolvedValue([{ id: 1, nombre: 'ADMIN' }]);
        const rolRes = await request(app)
            .get('/api/gestion/roles')
            .set('Authorization', `Bearer ${adminToken}`);
        expect(rolRes.status).toBe(200);

        jest.spyOn(models.DocumentoFiscal, 'findByPk').mockResolvedValue({ id: 2, pedido_id: 12, estado: 'ACEPTADO' });
        jest.spyOn(models.OutboxEvento, 'create').mockResolvedValue({ id: 7, destino: 'COMPROBANTES' });
        const corrRes = await request(app)
            .post('/api/gestion/fiscal/2/correccion')
            .set('Authorization', `Bearer ${adminToken}`)
            .send({ motivo: 'Error en RUC' });
        expect(corrRes.status).toBe(202);
    });
});
