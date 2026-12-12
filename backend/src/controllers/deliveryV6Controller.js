'use strict';

const crypto = require('crypto');
const { Entrega, Usuario, OutboxEvento } = require('../models');

const OTP_TTL_MINUTES = 10;
const OTP_MAX_INTENTOS = 5;

function hashOtp(entregaId, otpCode) {
    return crypto
        .createHash('sha256')
        .update(`${entregaId}:${String(otpCode).trim()}`)
        .digest('hex');
}

function sanitizarEntrega(entrega) {
    const plain = entrega && entrega.toJSON ? entrega.toJSON() : { ...entrega };
    delete plain.otp_hash;
    return plain;
}

// F35 — GET /api/gestion/delivery/asignadas
const listarAsignadas = async (req, res, next) => {
    try {
        const where = ['ADMIN', 'ALMACEN'].includes(req.usuario.rol)
            ? {}
            : { repartidor_id: req.usuario.id };
        const entregas = await Entrega.findAll({ where, order: [['id', 'DESC']] });
        return res.json({ data: entregas.map(sanitizarEntrega) });
    } catch (error) {
        return next(error);
    }
};

// F15 (gestion) — GET /api/gestion/delivery/:id
const consultarEntrega = async (req, res, next) => {
    try {
        const entrega = await Entrega.findByPk(req.params.id);
        if (!entrega) {
            return res.status(404).json({ error: 'Entrega no encontrada.' });
        }
        return res.json({ data: sanitizarEntrega(entrega) });
    } catch (error) {
        return next(error);
    }
};

// F17 — PUT /api/gestion/delivery/:id/asignacion
const asignarRepartidor = async (req, res, next) => {
    try {
        const repartidor_id = parseInt(req.body.repartidor_id, 10);
        if (!repartidor_id) {
            return res.status(400).json({ error: 'repartidor_id es obligatorio.' });
        }

        const entrega = await Entrega.findByPk(req.params.id);
        if (!entrega) {
            return res.status(404).json({ error: 'Entrega no encontrada.' });
        }

        const repartidor = await Usuario.findByPk(repartidor_id);
        if (!repartidor) {
            return res.status(404).json({ error: 'Repartidor no encontrado.' });
        }

        await entrega.update({
            repartidor_id,
            estado: entrega.estado === 'LISTO_PARA_DESPACHO' ? 'ASIGNADA' : entrega.estado,
            actualizado_en: new Date()
        });
        return res.json({ data: sanitizarEntrega(entrega) });
    } catch (error) {
        return next(error);
    }
};

// F16 — PATCH /api/gestion/delivery/:id/estado
const actualizarEstadoEntrega = async (req, res, next) => {
    try {
        const nuevoEstado = String(req.body.estado || '').toUpperCase();
        const permitidos = ['LISTO_PARA_DESPACHO', 'ASIGNADA', 'EN_RUTA', 'PENDIENTE_EVIDENCIA', 'ENTREGADO', 'INCIDENCIA'];
        if (!permitidos.includes(nuevoEstado)) {
            return res.status(400).json({ error: `Estado invalido. Permitidos: ${permitidos.join(', ')}` });
        }

        const entrega = await Entrega.findByPk(req.params.id);
        if (!entrega) {
            return res.status(404).json({ error: 'Entrega no encontrada.' });
        }

        // Regla V6: F16 inicia traslado solo con GRE aplicable aceptada
        if (nuevoEstado === 'EN_RUTA' && entrega.requiere_gre && !entrega.gre_aceptada) {
            return res.status(409).json({
                error: 'No se puede iniciar traslado (EN_RUTA) sin Guia de Remision Electronica (GRE) aceptada.'
            });
        }

        if (nuevoEstado === 'ENTREGADO' && !entrega.otp_verificado) {
            return res.status(409).json({
                error: 'La confirmacion ENTREGADO requiere verificacion previa de OTP (F36).'
            });
        }

        await entrega.update({
            estado: nuevoEstado,
            evidencia_s3_key: req.body.evidencia_s3_key || entrega.evidencia_s3_key,
            actualizado_en: new Date()
        });

        return res.json({ data: sanitizarEntrega(entrega) });
    } catch (error) {
        return next(error);
    }
};

// F36 — POST /api/gestion/delivery/:id/otp/solicitar
const solicitarOtp = async (req, res, next) => {
    try {
        const entrega = await Entrega.findByPk(req.params.id);
        if (!entrega) {
            return res.status(404).json({ error: 'Entrega no encontrada.' });
        }

        const otpCode = String(crypto.randomInt(100000, 1000000));
        const otpHash = hashOtp(entrega.id, otpCode);
        const expiraEn = new Date(Date.now() + OTP_TTL_MINUTES * 60 * 1000);

        await entrega.update({
            otp_hash: otpHash,
            otp_expira_en: expiraEn,
            otp_intentos: 0,
            otp_verificado: false,
            actualizado_en: new Date()
        });

        await OutboxEvento.create({
            event_id: `otp:entrega:${entrega.id}:${Date.now()}`,
            destino: 'NOTIFICACIONES',
            tipo_evento: 'DELIVERY_OTP',
            payload: {
                entrega_id: entrega.id,
                channel: req.body.channel || 'email',
                recipient: req.body.recipient || entrega.destinatario_contacto || '',
                subject: 'Codigo de verificacion de entrega BembaFarma',
                message: `Tu codigo OTP de entrega es ${otpCode}. Valido por ${OTP_TTL_MINUTES} minutos.`
            }
        });

        // Nunca exponer el OTP en la respuesta HTTP
        return res.status(202).json({
            message: 'OTP generado y encolado para entrega exclusiva al destinatario.',
            entrega_id: entrega.id,
            expira_en: expiraEn.toISOString()
        });
    } catch (error) {
        return next(error);
    }
};

// F36 — POST /api/gestion/delivery/:id/otp/verificar
const verificarOtp = async (req, res, next) => {
    try {
        const otp = String(req.body.otp || '').trim();
        const evidencia_s3_key = req.body.evidencia_s3_key ? String(req.body.evidencia_s3_key).trim() : null;
        if (!otp) {
            return res.status(400).json({ error: 'El codigo OTP es obligatorio.' });
        }

        const entrega = await Entrega.findByPk(req.params.id);
        if (!entrega) {
            return res.status(404).json({ error: 'Entrega no encontrada.' });
        }
        if (entrega.otp_verificado && entrega.estado === 'ENTREGADO') {
            return res.json({ data: sanitizarEntrega(entrega), idempotent_replay: true });
        }
        if (!entrega.otp_hash || !entrega.otp_expira_en) {
            return res.status(409).json({ error: 'No existe un OTP activo para esta entrega.' });
        }
        if (new Date(entrega.otp_expira_en) < new Date()) {
            return res.status(410).json({ error: 'El codigo OTP ha expirado. Solicita uno nuevo.' });
        }
        if (Number(entrega.otp_intentos) >= OTP_MAX_INTENTOS) {
            return res.status(429).json({ error: 'Se alcanzo el limite de intentos OTP.' });
        }

        const providedHash = Buffer.from(hashOtp(entrega.id, otp), 'hex');
        const expectedHash = Buffer.from(entrega.otp_hash, 'hex');
        const valid = providedHash.length === expectedHash.length && crypto.timingSafeEqual(providedHash, expectedHash);

        if (!valid) {
            await entrega.update({
                otp_intentos: Number(entrega.otp_intentos) + 1,
                actualizado_en: new Date()
            });
            return res.status(401).json({ error: 'Codigo OTP incorrecto.' });
        }

        const evidenciaFinal = evidencia_s3_key || entrega.evidencia_s3_key;
        const estadoFinal = evidenciaFinal ? 'ENTREGADO' : 'PENDIENTE_EVIDENCIA';

        await entrega.update({
            otp_verificado: true,
            otp_hash: null,
            evidencia_s3_key: evidenciaFinal,
            estado: estadoFinal,
            actualizado_en: new Date()
        });

        return res.json({ data: sanitizarEntrega(entrega) });
    } catch (error) {
        return next(error);
    }
};

module.exports = {
    listarAsignadas,
    consultarEntrega,
    asignarRepartidor,
    actualizarEstadoEntrega,
    solicitarOtp,
    verificarOtp
};
