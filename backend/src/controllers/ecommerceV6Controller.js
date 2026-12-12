'use strict';

const crypto = require('crypto');
const {
    sequelize,
    Producto,
    PedidoWeb,
    CarritoItem,
    ReservaStock,
    PagoIntento,
    Reembolso,
    Entrega,
    DocumentoFiscal,
    OutboxEvento
} = require('../models');
const { construirUrlDescargaFirmada } = require('../services/signedUrlService');

const RESERVA_TTL_MINUTES = 15;

// F03 — GET /api/clientes/carrito
const consultarCarrito = async (req, res, next) => {
    try {
        const items = await CarritoItem.findAll({
            where: { cliente_web_id: req.clienteWeb.id },
            include: [{ model: Producto, as: 'Producto', attributes: ['id', 'codigo', 'nombre', 'precio_unitario', 'stock_actual'] }],
            order: [['id', 'ASC']]
        });

        let total = 0;
        const data = items.map((item) => {
            const plain = item.toJSON ? item.toJSON() : item;
            const precio = Number(plain.Producto?.precio_unitario || 0);
            const cantidad = Number(plain.cantidad || 0);
            const subtotal = Number((precio * cantidad).toFixed(2));
            total = Number((total + subtotal).toFixed(2));
            return { ...plain, precio_unitario: precio, subtotal };
        });

        return res.json({ data, total, count: data.length });
    } catch (error) {
        return next(error);
    }
};

// F04 — POST /api/clientes/carrito
const agregarAlCarrito = async (req, res, next) => {
    try {
        const producto_id = parseInt(req.body.producto_id, 10);
        const cantidad = Number(req.body.cantidad);

        if (!producto_id || !Number.isFinite(cantidad) || cantidad <= 0) {
            return res.status(400).json({ error: 'producto_id y cantidad (> 0) son obligatorios.' });
        }

        const producto = await Producto.findOne({ where: { id: producto_id, estado: true } });
        if (!producto) {
            return res.status(404).json({ error: 'Producto no encontrado.' });
        }
        if (Number(producto.stock_actual) < cantidad) {
            return res.status(409).json({ error: 'Stock insuficiente para la cantidad solicitada.' });
        }

        const existente = await CarritoItem.findOne({
            where: { cliente_web_id: req.clienteWeb.id, producto_id }
        });

        if (existente) {
            const nuevaCantidad = Number(existente.cantidad) + cantidad;
            if (Number(producto.stock_actual) < nuevaCantidad) {
                return res.status(409).json({ error: 'Stock insuficiente para acumular en el carrito.' });
            }
            await existente.update({ cantidad: nuevaCantidad, actualizado_en: new Date() });
            return res.json({ data: existente });
        }

        const creado = await CarritoItem.create({
            cliente_web_id: req.clienteWeb.id,
            producto_id,
            cantidad,
            actualizado_en: new Date()
        });
        return res.status(201).json({ data: creado });
    } catch (error) {
        return next(error);
    }
};

// F05 — DELETE /api/clientes/carrito/:itemId
const quitarDelCarrito = async (req, res, next) => {
    try {
        const item = await CarritoItem.findOne({
            where: { id: req.params.itemId, cliente_web_id: req.clienteWeb.id }
        });
        if (!item) {
            return res.status(404).json({ error: 'Item no encontrado en tu carrito.' });
        }
        await item.destroy();
        return res.json({ message: 'Item eliminado del carrito.', id: item.id });
    } catch (error) {
        return next(error);
    }
};

// F06 — POST /api/clientes/reservas
const reservarStock = async (req, res, next) => {
    const t = await sequelize.transaction();
    try {
        const { pedido_id, sucursal_id = 1, items } = req.body;
        if (!pedido_id || !Array.isArray(items) || items.length === 0) {
            await t.rollback();
            return res.status(400).json({ error: 'pedido_id y lista de items son obligatorios.' });
        }

        const expira_en = new Date(Date.now() + RESERVA_TTL_MINUTES * 60 * 1000);
        const creadas = [];

        for (const item of items) {
            const producto_id = parseInt(item.producto_id, 10);
            const cantidad = Number(item.cantidad);
            if (!producto_id || !Number.isFinite(cantidad) || cantidad <= 0) {
                await t.rollback();
                return res.status(400).json({ error: 'Cada item requiere producto_id y cantidad > 0.' });
            }

            const producto = await Producto.findByPk(producto_id, { transaction: t, lock: t.LOCK.UPDATE });
            if (!producto || !producto.estado) {
                await t.rollback();
                return res.status(404).json({ error: `Producto ${producto_id} no disponible.` });
            }
            if (Number(producto.stock_actual) < cantidad) {
                await t.rollback();
                return res.status(409).json({ error: `Stock insuficiente para producto ${producto.nombre || producto_id}.` });
            }

            await producto.update({ stock_actual: Number(producto.stock_actual) - cantidad }, { transaction: t });

            const reserva = await ReservaStock.create({
                pedido_id: parseInt(pedido_id, 10),
                sucursal_id: parseInt(sucursal_id, 10) || 1,
                producto_id,
                cantidad,
                estado: 'ACTIVA',
                expira_en
            }, { transaction: t });
            creadas.push(reserva);
        }

        await t.commit();
        return res.status(201).json({ data: creadas, expira_en: expira_en.toISOString() });
    } catch (error) {
        await t.rollback();
        return next(error);
    }
};

// F09 — POST /api/clientes/cotizaciones
const crearCotizacion = async (req, res, next) => {
    try {
        const { items, entidad, telefono, mensaje_requerimiento } = req.body;
        if (!Array.isArray(items) || items.length === 0) {
            return res.status(400).json({ error: 'Se requiere al menos un producto para cotizar.' });
        }

        const detalle = [];
        let total = 0;
        for (const item of items) {
            const producto = await Producto.findOne({ where: { id: item.producto_id, estado: true } });
            const cantidad = Number(item.cantidad);
            if (!producto || !Number.isFinite(cantidad) || cantidad <= 0) {
                return res.status(400).json({ error: `Producto o cantidad invalida (${item.producto_id}).` });
            }
            const precio = Number(producto.precio_unitario || 0);
            const subtotal = Number((precio * cantidad).toFixed(2));
            total = Number((total + subtotal).toFixed(2));
            detalle.push({
                id: producto.id,
                codigo: producto.codigo,
                nombre: producto.nombre,
                cantidad,
                precio_unitario: precio,
                subtotal
            });
        }

        const cotizacion = await PedidoWeb.create({
            cliente_web_id: req.clienteWeb.id,
            nombre_completo: req.clienteWeb.nombre || req.clienteWeb.email || 'Cliente Web',
            entidad: entidad || null,
            email: req.clienteWeb.email || 'cliente@bembafarma.pe',
            telefono: telefono || '000000000',
            mensaje_requerimiento: mensaje_requerimiento || 'Cotizacion solicitada desde portal',
            productos_cotizados: JSON.stringify(detalle),
            estado: 'NUEVO'
        });

        return res.status(201).json({ data: cotizacion, detalle, total });
    } catch (error) {
        return next(error);
    }
};

// F11 — POST /api/clientes/pagos
const crearIntentoPago = async (req, res, next) => {
    try {
        const pedido_id = parseInt(req.body.pedido_id, 10);
        const monto = Number(req.body.monto);
        const moneda = String(req.body.moneda || 'PEN').toUpperCase();
        const idempotencyKey = String(
            req.headers['x-idempotency-key'] || req.body.idempotency_key || `pago:${req.clienteWeb.id}:${pedido_id}`
        );

        if (!pedido_id || !Number.isFinite(monto) || monto <= 0) {
            return res.status(400).json({ error: 'pedido_id y monto (> 0) son obligatorios.' });
        }

        const existente = await PagoIntento.findOne({ where: { idempotency_key: idempotencyKey } });
        if (existente) {
            return res.status(200).json({ data: existente, idempotent_replay: true });
        }

        const externo_id = `mp_${pedido_id}_${crypto.randomBytes(6).toString('hex')}`;
        const intento = await PagoIntento.create({
            pedido_id,
            proveedor: 'MERCADO_PAGO',
            externo_id,
            idempotency_key: idempotencyKey,
            monto: Number(monto.toFixed(2)),
            moneda,
            estado: 'PENDIENTE'
        });

        return res.status(201).json({ data: intento });
    } catch (error) {
        return next(error);
    }
};

// F26 — POST /api/clientes/pedidos/:id/cancelacion
const cancelarPedido = async (req, res, next) => {
    const t = await sequelize.transaction();
    try {
        const pedido = await PedidoWeb.findByPk(req.params.id, { transaction: t, lock: t.LOCK.UPDATE });
        if (!pedido) {
            await t.rollback();
            return res.status(404).json({ error: 'Pedido no encontrado.' });
        }
        if (Number(pedido.cliente_web_id) !== Number(req.clienteWeb.id)) {
            await t.rollback();
            return res.status(403).json({ error: 'No tienes permiso para cancelar este pedido.' });
        }
        if (['ATENDIDO', 'DESCARTADO'].includes(pedido.estado)) {
            await t.rollback();
            return res.status(409).json({ error: `El pedido en estado ${pedido.estado} no admite cancelacion directa.` });
        }

        await pedido.update({ estado: 'DESCARTADO' }, { transaction: t });

        const reservas = await ReservaStock.findAll({
            where: { pedido_id: pedido.id, estado: 'ACTIVA' },
            transaction: t
        });
        for (const r of reservas) {
            const prod = await Producto.findByPk(r.producto_id, { transaction: t, lock: t.LOCK.UPDATE });
            if (prod) {
                await prod.update({ stock_actual: Number(prod.stock_actual) + Number(r.cantidad) }, { transaction: t });
            }
            await r.update({ estado: 'LIBERADA', actualizado_en: new Date() }, { transaction: t });
        }

        const pagoAprobado = await PagoIntento.findOne({
            where: { pedido_id: pedido.id, estado: 'APROBADO' },
            transaction: t
        });
        let reembolso = null;
        if (pagoAprobado) {
            const key = `refund:cancelacion:${pedido.id}:${pagoAprobado.id}`;
            const [reg] = await Reembolso.findOrCreate({
                where: { idempotency_key: key },
                defaults: {
                    pago_intento_id: pagoAprobado.id,
                    pedido_id: pedido.id,
                    idempotency_key: key,
                    motivo: 'DEVOLUCION_AUTORIZADA',
                    monto: pagoAprobado.monto,
                    estado: 'AUTORIZADO'
                },
                transaction: t
            });
            reembolso = reg;
        }

        await OutboxEvento.create({
            event_id: `notif:pedido:${pedido.id}:cancelado:${Date.now()}`,
            destino: 'NOTIFICACIONES',
            tipo_evento: 'PEDIDO_CANCELADO',
            payload: { pedido_id: pedido.id, cliente_web_id: req.clienteWeb.id }
        }, { transaction: t });

        await t.commit();
        return res.json({
            data: pedido,
            reservas_liberadas: reservas.length,
            reembolso_encolado: Boolean(reembolso)
        });
    } catch (error) {
        await t.rollback();
        return next(error);
    }
};

// F15 (cliente) — GET /api/clientes/delivery/:id
const seguirDeliveryCliente = async (req, res, next) => {
    try {
        const entrega = await Entrega.findByPk(req.params.id);
        if (!entrega) {
            return res.status(404).json({ error: 'Entrega no encontrada.' });
        }
        if (Number(entrega.cliente_web_id) !== Number(req.clienteWeb.id)) {
            return res.status(403).json({ error: 'No tienes acceso a esta entrega.' });
        }
        const { otp_hash, ...safe } = entrega.toJSON ? entrega.toJSON() : entrega;
        return res.json({ data: safe });
    } catch (error) {
        return next(error);
    }
};

// F20 (cliente) — GET /api/clientes/documentos/:id/descarga
const descargarDocumentoCliente = async (req, res, next) => {
    try {
        const doc = await DocumentoFiscal.findByPk(req.params.id);
        if (!doc) {
            return res.status(404).json({ error: 'Documento no encontrado.' });
        }
        const pedido = await PedidoWeb.findByPk(doc.pedido_id);
        if (!pedido || Number(pedido.cliente_web_id) !== Number(req.clienteWeb.id)) {
            return res.status(403).json({ error: 'No tienes permiso para descargar este documento.' });
        }
        const s3Key = doc.s3_pdf_key || doc.s3_xml_key;
        if (!s3Key) {
            return res.status(409).json({ error: 'El documento aun no cuenta con archivo generado.' });
        }
        const signed = construirUrlDescargaFirmada(s3Key, { scope: 'clientes' });
        return res.json({ data: signed });
    } catch (error) {
        return next(error);
    }
};

module.exports = {
    consultarCarrito,
    agregarAlCarrito,
    quitarDelCarrito,
    reservarStock,
    crearCotizacion,
    crearIntentoPago,
    cancelarPedido,
    seguirDeliveryCliente,
    descargarDocumentoCliente
};
