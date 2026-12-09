'use strict';

const express = require('express');

const { auth, requireRol } = require('../middleware/authMiddleware');
const { autenticarClienteWeb } = require('../middleware/clienteWebAuth');

const productosController = require('../controllers/productosController');
const pedidosWebController = require('../controllers/pedidosWebController');
const despachoController = require('../controllers/despachoController');
const clientesWebController = require('../controllers/clientesWebController');
const kardexController = require('../controllers/kardexController');

const router = express.Router();

const noImplementado = (caso) => (_req, res) =>
    res.status(501).json({
        error: 'Caso de uso aun no implementado en APP-01',
        caso
    });

router.use('/publico', require('./productos'));
router.get('/publico/catalogo/:id/ficha', productosController.obtenerLotes);

router.post('/clientes/registro', clientesWebController.registro);
router.post('/clientes/login', clientesWebController.login);
router.get('/clientes/perfil', autenticarClienteWeb, clientesWebController.perfil);
router.get('/clientes/mis-pedidos', autenticarClienteWeb, clientesWebController.misPedidos);

router.post('/clientes/pedidos', autenticarClienteWeb, (req, res, next) => {
    req.body.cliente_web_id = req.clienteWeb.id;
    return pedidosWebController.crearDesdeWeb(req, res, next);
});
router.get('/clientes/pedidos', autenticarClienteWeb, (req, res, next) => {
    req.params.clienteId = req.clienteWeb.id;
    return pedidosWebController.historialPorCliente(req, res, next);
});
router.post('/clientes/pedidos/:id/cancelacion', autenticarClienteWeb, noImplementado('F26 cancelar pedido'));

router.get('/clientes/carrito', autenticarClienteWeb, noImplementado('F03 consultar carrito'));
router.post('/clientes/carrito', autenticarClienteWeb, noImplementado('F04 agregar al carrito'));
router.delete('/clientes/carrito/:itemId', autenticarClienteWeb, noImplementado('F05 quitar del carrito'));

router.post('/clientes/reservas', autenticarClienteWeb, noImplementado('F06 reservar stock'));
router.post('/clientes/cotizaciones', autenticarClienteWeb, noImplementado('F09 cotizacion'));
router.post('/clientes/pagos', autenticarClienteWeb, noImplementado('F11 intento de pago'));

router.get('/clientes/delivery/:id', autenticarClienteWeb, noImplementado('F15 seguimiento de entrega'));
router.get('/clientes/documentos/:id/descarga', autenticarClienteWeb, noImplementado('F20 descarga firmada'));

router.use('/gestion/productos', require('./productos'));
router.use('/gestion/kardex', require('./kardex'));
router.use('/gestion/compras', require('./ordenes.routes'));
router.use('/gestion/proveedores', require('./proveedores.routes'));
router.use('/gestion/facturas', require('./facturas.routes'));
router.use('/gestion/guias-remision', require('./guias.routes'));
router.use('/gestion/lotes', require('./lotes.routes'));
router.use('/gestion/documentos', require('./documentos.routes'));
router.use('/gestion/reportes', require('./reportes'));
router.use('/gestion/usuarios', require('./usuarios.routes'));
router.use('/gestion/clientes', require('./clientes.routes'));
router.use('/gestion/categorias', require('./categorias'));
router.use('/gestion/alertas', require('./alertas.routes'));
router.use('/gestion/dispositivos', require('./dispositivos.routes'));
router.use('/gestion/ia', require('./ia'));

router.post('/gestion/inventario/ajustes', auth, requireRol('ADMIN'), kardexController.ajuste);
router.get('/gestion/pedidos', auth, pedidosWebController.listar);
router.post('/gestion/pedidos/:id/preparacion', auth, requireRol('ADMIN', 'ALMACEN'), despachoController.despacharPedido);
router.patch('/gestion/delivery/:id/estado', auth, pedidosWebController.actualizarEstado);

router.get('/gestion/delivery/asignadas', auth, noImplementado('F35 entregas asignadas'));
router.get('/gestion/delivery/:id', auth, noImplementado('F15 consultar entrega'));
router.put('/gestion/delivery/:id/asignacion', auth, requireRol('ADMIN', 'ALMACEN'), noImplementado('F17 asignar repartidor'));
router.post('/gestion/delivery/:id/otp/solicitar', auth, noImplementado('F36 solicitar OTP'));
router.post('/gestion/delivery/:id/otp/verificar', auth, noImplementado('F36 verificar OTP'));

router.post('/gestion/ventas', auth, requireRol('ADMIN', 'ALMACEN'), noImplementado('F10 venta POS'));
router.post('/gestion/ventas/:id/devolucion', auth, requireRol('ADMIN', 'ALMACEN'), noImplementado('F30 devolucion POS'));
router.post('/gestion/cajas/apertura', auth, requireRol('ADMIN', 'ALMACEN'), noImplementado('F28 apertura de caja'));
router.post('/gestion/cajas/:id/cierre', auth, requireRol('ADMIN', 'ALMACEN'), noImplementado('F29 cierre de caja'));

router.post('/gestion/compras/:id/recepcion', auth, requireRol('ADMIN', 'ALMACEN'), noImplementado('F14 recepcion de compra'));
router.post('/gestion/compras/:id/aprobacion', auth, requireRol('ADMIN', 'ALMACEN'), noImplementado('F32 aprobacion de compra'));
router.post('/gestion/compras/:id/cancelacion', auth, requireRol('ADMIN', 'ALMACEN'), noImplementado('F33 cancelacion de compra'));

router.put('/gestion/productos/:id/precio', auth, requireRol('ADMIN'), noImplementado('F22 precio/promocion'));
router.put('/gestion/productos/:id/ficha', auth, requireRol('ADMIN'), noImplementado('F23 publicar ficha'));

router.post('/gestion/pagos/:id/reembolso', auth, requireRol('ADMIN'), noImplementado('F12 reembolso durable'));
router.get('/gestion/documentos/:id/descarga', auth, noImplementado('F20 descarga firmada'));
router.get('/gestion/fiscal/:id', auth, noImplementado('F40 consultar documento fiscal'));
router.post('/gestion/fiscal/:id/correccion', auth, requireRol('ADMIN'), noImplementado('F40 correccion fiscal'));

router.use('/gestion/sucursales', auth, requireRol('ADMIN'), noImplementado('F37 sucursales'));
router.use('/gestion/roles', auth, requireRol('ADMIN'), noImplementado('F39 roles'));

router.use('/auth', require('./auth'));

module.exports = router;
