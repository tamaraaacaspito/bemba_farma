'use strict';

const {
    sequelize,
    Producto,
    MovimientoKardex,
    OrdenCompra,
    DetalleOrden,
    CajaSesion,
    VentaPos,
    OutboxEvento
} = require('../models');

// F28 — POST /api/gestion/cajas/apertura
const abrirCaja = async (req, res, next) => {
    try {
        const sucursal_id = parseInt(req.body.sucursal_id, 10) || 1;
        const monto_inicial = Number(req.body.monto_inicial ?? 0);
        if (!Number.isFinite(monto_inicial) || monto_inicial < 0) {
            return res.status(400).json({ error: 'monto_inicial debe ser un numero mayor o igual a 0.' });
        }

        const abierta = await CajaSesion.findOne({
            where: { usuario_id: req.usuario.id, estado: 'ABIERTA' }
        });
        if (abierta) {
            return res.status(409).json({ error: 'Ya cuentas con una caja abierta.', caja_id: abierta.id });
        }

        const caja = await CajaSesion.create({
            sucursal_id,
            usuario_id: req.usuario.id,
            monto_inicial: Number(monto_inicial.toFixed(2)),
            monto_esperado: Number(monto_inicial.toFixed(2)),
            estado: 'ABIERTA'
        });

        return res.status(201).json({ data: caja });
    } catch (error) {
        return next(error);
    }
};

// F29 — POST /api/gestion/cajas/:id/cierre
const cerrarCaja = async (req, res, next) => {
    try {
        const monto_cierre = Number(req.body.monto_cierre);
        if (!Number.isFinite(monto_cierre) || monto_cierre < 0) {
            return res.status(400).json({ error: 'monto_cierre (>= 0) es obligatorio.' });
        }

        const caja = await CajaSesion.findByPk(req.params.id);
        if (!caja) {
            return res.status(404).json({ error: 'Sesion de caja no encontrada.' });
        }
        if (caja.estado !== 'ABIERTA') {
            return res.status(409).json({ error: 'La caja ya se encuentra cerrada.' });
        }

        const esperado = Number(caja.monto_esperado || 0);
        const diferencia = Number((monto_cierre - esperado).toFixed(2));
        await caja.update({
            monto_cierre: Number(monto_cierre.toFixed(2)),
            diferencia,
            estado: 'CERRADA',
            cerrada_en: new Date()
        });

        return res.json({ data: caja });
    } catch (error) {
        return next(error);
    }
};

// F10 — POST /api/gestion/ventas
const registrarVentaPos = async (req, res, next) => {
    const t = await sequelize.transaction();
    try {
        const { items, cliente_id = null, tipo_comprobante = 'BOLETA', sucursal_id = 1 } = req.body;
        if (!Array.isArray(items) || items.length === 0) {
            await t.rollback();
            return res.status(400).json({ error: 'La venta POS requiere al menos un item.' });
        }

        const caja = await CajaSesion.findOne({
            where: { usuario_id: req.usuario.id, estado: 'ABIERTA' },
            transaction: t,
            lock: t.LOCK.UPDATE
        });
        if (!caja) {
            await t.rollback();
            return res.status(409).json({ error: 'Debes abrir una sesion de caja (F28) antes de registrar ventas POS.' });
        }

        let total = 0;
        const detalle = [];
        for (const item of items) {
            const producto = await Producto.findByPk(item.producto_id, { transaction: t, lock: t.LOCK.UPDATE });
            const cantidad = Number(item.cantidad);
            if (!producto || !producto.estado || !Number.isFinite(cantidad) || cantidad <= 0) {
                await t.rollback();
                return res.status(400).json({ error: `Producto o cantidad invalida (${item.producto_id}).` });
            }
            if (Number(producto.stock_actual) < cantidad) {
                await t.rollback();
                return res.status(409).json({ error: `Stock insuficiente para ${producto.nombre}.` });
            }

            const precio = Number(producto.precio_unitario || 0);
            const subtotal = Number((precio * cantidad).toFixed(2));
            total = Number((total + subtotal).toFixed(2));

            await producto.update({ stock_actual: Number(producto.stock_actual) - cantidad }, { transaction: t });
            await MovimientoKardex.create({
                producto_id: producto.id,
                usuario_id: req.usuario.id,
                tipo_movimiento_id: 2,
                cantidad,
                observacion: 'Venta POS (F10)'
            }, { transaction: t });

            detalle.push({
                producto_id: producto.id,
                nombre: producto.nombre,
                cantidad,
                precio_unitario: precio,
                subtotal
            });
        }

        const venta = await VentaPos.create({
            caja_sesion_id: caja.id,
            sucursal_id: parseInt(sucursal_id, 10) || caja.sucursal_id,
            usuario_id: req.usuario.id,
            cliente_id,
            tipo_comprobante: String(tipo_comprobante).toUpperCase(),
            items: detalle,
            total,
            estado: 'COMPLETADA'
        }, { transaction: t });

        await caja.update({
            monto_esperado: Number((Number(caja.monto_esperado || 0) + total).toFixed(2))
        }, { transaction: t });

        await OutboxEvento.create({
            event_id: `fiscal:pos:${venta.id}`,
            destino: 'COMPROBANTES',
            tipo_evento: 'VENTA_POS_COMPROBANTE',
            payload: { pedido_id: venta.id, tipo: venta.tipo_comprobante, total }
        }, { transaction: t });

        await t.commit();
        return res.status(201).json({ data: venta });
    } catch (error) {
        await t.rollback();
        return next(error);
    }
};

// F30 — POST /api/gestion/ventas/:id/devolucion
const devolverVentaPos = async (req, res, next) => {
    const t = await sequelize.transaction();
    try {
        const venta = await VentaPos.findByPk(req.params.id, { transaction: t, lock: t.LOCK.UPDATE });
        if (!venta) {
            await t.rollback();
            return res.status(404).json({ error: 'Venta POS no encontrada.' });
        }
        if (venta.estado === 'DEVUELTA') {
            await t.rollback();
            return res.status(409).json({ error: 'La venta ya fue devuelta previamente.' });
        }

        const items = Array.isArray(venta.items) ? venta.items : [];
        for (const item of items) {
            const producto = await Producto.findByPk(item.producto_id, { transaction: t, lock: t.LOCK.UPDATE });
            if (producto) {
                await producto.update(
                    { stock_actual: Number(producto.stock_actual) + Number(item.cantidad) },
                    { transaction: t }
                );
                await MovimientoKardex.create({
                    producto_id: producto.id,
                    usuario_id: req.usuario.id,
                    tipo_movimiento_id: 1,
                    cantidad: Number(item.cantidad),
                    observacion: `Devolucion Venta POS #${venta.id} (F30)`
                }, { transaction: t });
            }
        }

        await venta.update({ estado: 'DEVUELTA' }, { transaction: t });
        await OutboxEvento.create({
            event_id: `fiscal:nc:pos:${venta.id}`,
            destino: 'COMPROBANTES',
            tipo_evento: 'NOTA_CREDITO_POS',
            payload: { pedido_id: venta.id, tipo: 'NOTA_CREDITO', motivo: req.body.motivo || 'Devolucion POS' }
        }, { transaction: t });

        await t.commit();
        return res.json({ data: venta });
    } catch (error) {
        await t.rollback();
        return next(error);
    }
};

// F32 — POST /api/gestion/compras/:id/aprobacion
const aprobarCompra = async (req, res, next) => {
    try {
        const orden = await OrdenCompra.findByPk(req.params.id);
        if (!orden) {
            return res.status(404).json({ error: 'Orden de compra no encontrada.' });
        }
        if ([3, 4].includes(Number(orden.estado_id))) {
            return res.status(409).json({ error: 'La orden ya fue recibida o cancelada.' });
        }
        await orden.update({ estado_id: 2 });
        return res.json({ data: orden, estado: 'APROBADA' });
    } catch (error) {
        return next(error);
    }
};

// F33 — POST /api/gestion/compras/:id/cancelacion
const cancelarCompra = async (req, res, next) => {
    try {
        const orden = await OrdenCompra.findByPk(req.params.id);
        if (!orden) {
            return res.status(404).json({ error: 'Orden de compra no encontrada.' });
        }
        if (Number(orden.estado_id) === 3) {
            return res.status(409).json({ error: 'No se puede cancelar una compra ya recibida.' });
        }
        await orden.update({ estado_id: 4 });
        return res.json({ data: orden, estado: 'CANCELADA' });
    } catch (error) {
        return next(error);
    }
};

// F14 — POST /api/gestion/compras/:id/recepcion
const recibirCompra = async (req, res, next) => {
    const t = await sequelize.transaction();
    try {
        const orden = await OrdenCompra.findByPk(req.params.id, { transaction: t, lock: t.LOCK.UPDATE });
        if (!orden) {
            await t.rollback();
            return res.status(404).json({ error: 'Orden de compra no encontrada.' });
        }
        if (Number(orden.estado_id) === 4) {
            await t.rollback();
            return res.status(409).json({ error: 'No se puede recibir una orden cancelada.' });
        }

        const detalles = Array.isArray(req.body.items) && req.body.items.length > 0
            ? req.body.items
            : await DetalleOrden.findAll({ where: { orden_compra_id: orden.id }, transaction: t });

        for (const item of detalles) {
            const producto = await Producto.findByPk(item.producto_id, { transaction: t, lock: t.LOCK.UPDATE });
            const cantidad = Number(item.cantidad);
            if (producto && Number.isFinite(cantidad) && cantidad > 0) {
                await producto.update(
                    { stock_actual: Number(producto.stock_actual) + cantidad },
                    { transaction: t }
                );
                await MovimientoKardex.create({
                    producto_id: producto.id,
                    usuario_id: req.usuario.id,
                    tipo_movimiento_id: 1,
                    cantidad,
                    observacion: `Recepcion Orden de Compra #${orden.id} (F14)`
                }, { transaction: t });
            }
        }

        await orden.update({ estado_id: 3 }, { transaction: t });
        await t.commit();
        return res.json({ data: orden, estado: 'RECIBIDA', items_recibidos: detalles.length });
    } catch (error) {
        await t.rollback();
        return next(error);
    }
};

module.exports = {
    abrirCaja,
    cerrarCaja,
    registrarVentaPos,
    devolverVentaPos,
    aprobarCompra,
    cancelarCompra,
    recibirCompra
};
