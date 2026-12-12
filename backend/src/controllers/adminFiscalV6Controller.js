'use strict';

const {
    sequelize,
    Producto,
    Documento,
    PagoIntento,
    Reembolso,
    DocumentoFiscal,
    OutboxEvento,
    Sucursal,
    Rol
} = require('../models');
const { construirUrlDescargaFirmada } = require('../services/signedUrlService');

// F22 — PUT /api/gestion/productos/:id/precio
const actualizarPrecioProducto = async (req, res, next) => {
    try {
        const precio_unitario = Number(req.body.precio_unitario);
        if (!Number.isFinite(precio_unitario) || precio_unitario < 0) {
            return res.status(400).json({ error: 'precio_unitario debe ser un numero mayor o igual a 0.' });
        }

        const producto = await Producto.findByPk(req.params.id);
        if (!producto) {
            return res.status(404).json({ error: 'Producto no encontrado.' });
        }

        await producto.update({ precio_unitario: Number(precio_unitario.toFixed(2)) });
        return res.json({ data: producto });
    } catch (error) {
        return next(error);
    }
};

// F23 — PUT /api/gestion/productos/:id/ficha
const publicarFichaProducto = async (req, res, next) => {
    try {
        const ficha_s3_key = String(req.body.ficha_s3_key || '').trim();
        if (!ficha_s3_key || !ficha_s3_key.startsWith('fichas/')) {
            return res.status(400).json({ error: 'ficha_s3_key es obligatorio y debe iniciar con fichas/.' });
        }

        const producto = await Producto.findByPk(req.params.id);
        if (!producto) {
            return res.status(404).json({ error: 'Producto no encontrado.' });
        }

        const doc = await Documento.create({
            tipo_doc: 'FICHA_TECNICA',
            numero_doc: `FICHA-${producto.codigo || producto.id}`,
            blob_url: ficha_s3_key,
            estado: 'ACTIVO',
            usuario_id: req.usuario.id
        });

        return res.json({ data: doc, producto_id: producto.id });
    } catch (error) {
        return next(error);
    }
};

// F12 — POST /api/gestion/pagos/:id/reembolso
const autorizarReembolso = async (req, res, next) => {
    const t = await sequelize.transaction();
    try {
        const monto = Number(req.body.monto);
        const motivo = String(req.body.motivo || 'DEVOLUCION_AUTORIZADA').trim();
        if (!Number.isFinite(monto) || monto <= 0 || !motivo) {
            await t.rollback();
            return res.status(400).json({ error: 'monto (> 0) y motivo son obligatorios.' });
        }

        const pago = await PagoIntento.findByPk(req.params.id, { transaction: t, lock: t.LOCK.UPDATE });
        if (!pago) {
            await t.rollback();
            return res.status(404).json({ error: 'Pago no encontrado.' });
        }
        if (pago.estado !== 'APROBADO') {
            await t.rollback();
            return res.status(409).json({ error: 'Solo se pueden reembolsar pagos en estado APROBADO.' });
        }

        const existentes = await Reembolso.findAll({
            where: { pago_intento_id: pago.id },
            transaction: t
        });
        const comprometido = existentes
            .filter((r) => ['AUTORIZADO', 'EN_PROCESO', 'COMPLETADO'].includes(r.estado))
            .reduce((acc, r) => acc + Number(r.monto || 0), 0);

        // Regla V6: confirmado + pendiente <= saldo total reembolsable
        if (Number((comprometido + monto).toFixed(2)) > Number(Number(pago.monto).toFixed(2))) {
            await t.rollback();
            return res.status(409).json({
                error: 'El monto excede el saldo reembolsable disponible del pago.',
                saldo_disponible: Number((Number(pago.monto) - comprometido).toFixed(2))
            });
        }

        const idempotencyKey = String(
            req.headers['x-idempotency-key'] || req.body.idempotency_key || `refund:manual:${pago.id}:${Date.now()}`
        );
        const [reembolso, created] = await Reembolso.findOrCreate({
            where: { idempotency_key: idempotencyKey },
            defaults: {
                pago_intento_id: pago.id,
                pedido_id: pago.pedido_id,
                idempotency_key: idempotencyKey,
                motivo,
                monto: Number(monto.toFixed(2)),
                estado: 'AUTORIZADO'
            },
            transaction: t
        });

        await t.commit();
        return res.status(created ? 201 : 200).json({ data: reembolso, idempotent_replay: !created });
    } catch (error) {
        await t.rollback();
        return next(error);
    }
};

// F20 (gestion) — GET /api/gestion/documentos/:id/descarga
const descargarDocumentoGestion = async (req, res, next) => {
    try {
        const docFiscal = await DocumentoFiscal.findByPk(req.params.id);
        const doc = docFiscal || await Documento.findByPk(req.params.id);
        if (!doc) {
            return res.status(404).json({ error: 'Documento no encontrado.' });
        }

        const s3Key = doc.s3_pdf_key || doc.s3_xml_key || doc.blob_url;
        if (!s3Key) {
            return res.status(409).json({ error: 'El documento no tiene ruta S3 disponible.' });
        }

        const signed = construirUrlDescargaFirmada(s3Key, { scope: 'gestion' });
        return res.json({ data: signed });
    } catch (error) {
        return next(error);
    }
};

// F40 — GET /api/gestion/fiscal/:id
const consultarDocumentoFiscal = async (req, res, next) => {
    try {
        const doc = await DocumentoFiscal.findByPk(req.params.id);
        if (!doc) {
            return res.status(404).json({ error: 'Documento fiscal no encontrado.' });
        }
        return res.json({ data: doc });
    } catch (error) {
        return next(error);
    }
};

// F40 — POST /api/gestion/fiscal/:id/correccion
const corregirDocumentoFiscal = async (req, res, next) => {
    try {
        const motivo = String(req.body.motivo || '').trim();
        if (!motivo) {
            return res.status(400).json({ error: 'El motivo de correccion fiscal es obligatorio.' });
        }

        const doc = await DocumentoFiscal.findByPk(req.params.id);
        if (!doc) {
            return res.status(404).json({ error: 'Documento fiscal no encontrado.' });
        }

        const evento = await OutboxEvento.create({
            event_id: `fiscal:correccion:${doc.id}:${Date.now()}`,
            destino: 'COMPROBANTES',
            tipo_evento: 'CORRECCION_FISCAL',
            payload: {
                documento_fiscal_id: doc.id,
                pedido_id: doc.pedido_id,
                tipo: req.body.tipo || 'NOTA_CREDITO',
                motivo,
                solicitado_por: req.usuario.id
            }
        });

        return res.status(202).json({
            message: 'Solicitud de correccion fiscal encolada en Outbox.',
            data: evento
        });
    } catch (error) {
        return next(error);
    }
};

// F37 — Sucursales (GET/POST/PATCH)
const listarSucursales = async (_req, res, next) => {
    try {
        const rows = await Sucursal.findAll({ order: [['id', 'ASC']] });
        return res.json({ data: rows });
    } catch (error) {
        return next(error);
    }
};

const crearSucursal = async (req, res, next) => {
    try {
        const codigo = String(req.body.codigo || '').trim();
        const nombre = String(req.body.nombre || '').trim();
        if (!codigo || !nombre) {
            return res.status(400).json({ error: 'codigo y nombre son obligatorios.' });
        }
        const existe = await Sucursal.findOne({ where: { codigo } });
        if (existe) {
            return res.status(409).json({ error: `Ya existe la sucursal con codigo ${codigo}.` });
        }
        const created = await Sucursal.create({
            codigo,
            nombre,
            direccion: req.body.direccion || null,
            activa: req.body.activa !== undefined ? Boolean(req.body.activa) : true
        });
        return res.status(201).json({ data: created });
    } catch (error) {
        return next(error);
    }
};

const actualizarSucursal = async (req, res, next) => {
    try {
        const sucursal = await Sucursal.findByPk(req.params.id);
        if (!sucursal) {
            return res.status(404).json({ error: 'Sucursal no encontrada.' });
        }
        const cambios = {};
        if (req.body.codigo !== undefined) cambios.codigo = String(req.body.codigo).trim();
        if (req.body.nombre !== undefined) cambios.nombre = String(req.body.nombre).trim();
        if (req.body.direccion !== undefined) cambios.direccion = req.body.direccion;
        if (req.body.activa !== undefined) cambios.activa = Boolean(req.body.activa);
        await sucursal.update(cambios);
        return res.json({ data: sucursal });
    } catch (error) {
        return next(error);
    }
};

// F39 — Roles (GET/POST/PATCH)
const listarRoles = async (_req, res, next) => {
    try {
        const rows = await Rol.findAll({ order: [['id', 'ASC']] });
        return res.json({ data: rows });
    } catch (error) {
        return next(error);
    }
};

const crearRol = async (req, res, next) => {
    try {
        const nombre = String(req.body.nombre || '').trim().toUpperCase();
        if (!nombre) {
            return res.status(400).json({ error: 'nombre del rol es obligatorio.' });
        }
        const existe = await Rol.findOne({ where: { nombre } });
        if (existe) {
            return res.status(409).json({ error: `El rol ${nombre} ya existe.` });
        }
        const created = await Rol.create({ nombre });
        return res.status(201).json({ data: created });
    } catch (error) {
        return next(error);
    }
};

const actualizarRol = async (req, res, next) => {
    try {
        const rol = await Rol.findByPk(req.params.id);
        if (!rol) {
            return res.status(404).json({ error: 'Rol no encontrado.' });
        }
        const nombre = String(req.body.nombre || '').trim().toUpperCase();
        if (!nombre) {
            return res.status(400).json({ error: 'nombre del rol no puede estar vacio.' });
        }
        await rol.update({ nombre });
        return res.json({ data: rol });
    } catch (error) {
        return next(error);
    }
};

module.exports = {
    actualizarPrecioProducto,
    publicarFichaProducto,
    autorizarReembolso,
    descargarDocumentoGestion,
    consultarDocumentoFiscal,
    corregirDocumentoFiscal,
    listarSucursales,
    crearSucursal,
    actualizarSucursal,
    listarRoles,
    crearRol,
    actualizarRol
};
