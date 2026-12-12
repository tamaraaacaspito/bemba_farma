'use strict';

const express = require('express');

const { auth, requireRol } = require('../middleware/authMiddleware');
const { autenticarClienteWeb } = require('../middleware/clienteWebAuth');

const pedidosWebController = require('../controllers/pedidosWebController');
const despachoController = require('../controllers/despachoController');
const clientesWebController = require('../controllers/clientesWebController');
const kardexController = require('../controllers/kardexController');

const ecommerceV6 = require('../controllers/ecommerceV6Controller');
const deliveryV6 = require('../controllers/deliveryV6Controller');
const posComprasV6 = require('../controllers/posComprasV6Controller');
const adminFiscalV6 = require('../controllers/adminFiscalV6Controller');

const router = express.Router();

// ─── Público (sin sesión) ────────────────────────────────────────────────────
router.use('/publico', require('./productos.public'));

// ─── Clientes autenticados (/clientes/*) ─────────────────────────────────────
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
router.post('/clientes/pedidos/:id/cancelacion', autenticarClienteWeb, ecommerceV6.cancelarPedido);

router.get('/clientes/carrito', autenticarClienteWeb, ecommerceV6.consultarCarrito);
router.post('/clientes/carrito', autenticarClienteWeb, ecommerceV6.agregarAlCarrito);
router.delete('/clientes/carrito/:itemId', autenticarClienteWeb, ecommerceV6.quitarDelCarrito);

router.post('/clientes/reservas', autenticarClienteWeb, ecommerceV6.reservarStock);
router.post('/clientes/cotizaciones', autenticarClienteWeb, ecommerceV6.crearCotizacion);
router.post('/clientes/pagos', autenticarClienteWeb, ecommerceV6.crearIntentoPago);

router.get('/clientes/delivery/:id', autenticarClienteWeb, ecommerceV6.seguirDeliveryCliente);
router.get('/clientes/documentos/:id/descarga', autenticarClienteWeb, ecommerceV6.descargarDocumentoCliente);

// ─── Gestión interna (/gestion/*) ────────────────────────────────────────────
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

// Delivery y OTP (F15, F16, F17, F35, F36)
router.get('/gestion/delivery/asignadas', auth, deliveryV6.listarAsignadas);
router.get('/gestion/delivery/:id', auth, deliveryV6.consultarEntrega);
router.put('/gestion/delivery/:id/asignacion', auth, requireRol('ADMIN', 'ALMACEN'), deliveryV6.asignarRepartidor);
router.patch('/gestion/delivery/:id/estado', auth, requireRol('ADMIN', 'ALMACEN'), deliveryV6.actualizarEstadoEntrega);
router.post('/gestion/delivery/:id/otp/solicitar', auth, deliveryV6.solicitarOtp);
router.post('/gestion/delivery/:id/otp/verificar', auth, deliveryV6.verificarOtp);

// Ventas POS y Caja (F10, F28, F29, F30)
router.post('/gestion/ventas', auth, requireRol('ADMIN', 'ALMACEN'), posComprasV6.registrarVentaPos);
router.post('/gestion/ventas/:id/devolucion', auth, requireRol('ADMIN', 'ALMACEN'), posComprasV6.devolverVentaPos);
router.post('/gestion/cajas/apertura', auth, requireRol('ADMIN', 'ALMACEN'), posComprasV6.abrirCaja);
router.post('/gestion/cajas/:id/cierre', auth, requireRol('ADMIN', 'ALMACEN'), posComprasV6.cerrarCaja);

// Compras ciclo completo (F14, F32, F33)
router.post('/gestion/compras/:id/recepcion', auth, requireRol('ADMIN', 'ALMACEN'), posComprasV6.recibirCompra);
router.post('/gestion/compras/:id/aprobacion', auth, requireRol('ADMIN', 'ALMACEN'), posComprasV6.aprobarCompra);
router.post('/gestion/compras/:id/cancelacion', auth, requireRol('ADMIN', 'ALMACEN'), posComprasV6.cancelarCompra);

// Catálogo avanzado (F22, F23)
router.put('/gestion/productos/:id/precio', auth, requireRol('ADMIN'), adminFiscalV6.actualizarPrecioProducto);
router.put('/gestion/productos/:id/ficha', auth, requireRol('ADMIN'), adminFiscalV6.publicarFichaProducto);

// Pagos, Documentos firmados y Fiscal (F12, F20, F40)
router.post('/gestion/pagos/:id/reembolso', auth, requireRol('ADMIN'), adminFiscalV6.autorizarReembolso);
router.get('/gestion/documentos/:id/descarga', auth, adminFiscalV6.descargarDocumentoGestion);
router.get('/gestion/fiscal/:id', auth, adminFiscalV6.consultarDocumentoFiscal);
router.post('/gestion/fiscal/:id/correccion', auth, requireRol('ADMIN'), adminFiscalV6.corregirDocumentoFiscal);

// Maestros: Sucursales y Roles (F37, F39)
router.get('/gestion/sucursales', auth, requireRol('ADMIN'), adminFiscalV6.listarSucursales);
router.post('/gestion/sucursales', auth, requireRol('ADMIN'), adminFiscalV6.crearSucursal);
router.patch('/gestion/sucursales/:id', auth, requireRol('ADMIN'), adminFiscalV6.actualizarSucursal);

router.get('/gestion/roles', auth, requireRol('ADMIN'), adminFiscalV6.listarRoles);
router.post('/gestion/roles', auth, requireRol('ADMIN'), adminFiscalV6.crearRol);
router.patch('/gestion/roles/:id', auth, requireRol('ADMIN'), adminFiscalV6.actualizarRol);

router.use('/auth', require('./auth'));

module.exports = router;
