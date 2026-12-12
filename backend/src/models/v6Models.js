'use strict';

const { DataTypes } = require('sequelize');
const { sequelize } = require('../config/db');

const Sucursal = sequelize.define('Sucursal', {
    id: { type: DataTypes.INTEGER, primaryKey: true, autoIncrement: true },
    codigo: { type: DataTypes.STRING(32), allowNull: false, unique: true },
    nombre: { type: DataTypes.STRING(150), allowNull: false },
    direccion: { type: DataTypes.STRING(255), allowNull: true },
    activa: { type: DataTypes.BOOLEAN, allowNull: false, defaultValue: true }
}, {
    tableName: 'sucursales',
    timestamps: false,
    underscored: true
});

const CarritoItem = sequelize.define('CarritoItem', {
    id: { type: DataTypes.INTEGER, primaryKey: true, autoIncrement: true },
    cliente_web_id: { type: DataTypes.INTEGER, allowNull: false },
    producto_id: { type: DataTypes.INTEGER, allowNull: false },
    cantidad: { type: DataTypes.DECIMAL(12, 3), allowNull: false },
    actualizado_en: { type: DataTypes.DATE, allowNull: false, defaultValue: DataTypes.NOW }
}, {
    tableName: 'carrito_items',
    timestamps: false,
    underscored: true
});

const ReservaStock = sequelize.define('ReservaStock', {
    id: { type: DataTypes.INTEGER, primaryKey: true, autoIncrement: true },
    pedido_id: { type: DataTypes.INTEGER, allowNull: false },
    sucursal_id: { type: DataTypes.INTEGER, allowNull: false, defaultValue: 1 },
    producto_id: { type: DataTypes.INTEGER, allowNull: false },
    cantidad: { type: DataTypes.DECIMAL(12, 3), allowNull: false },
    estado: { type: DataTypes.STRING(24), allowNull: false, defaultValue: 'ACTIVA' },
    expira_en: { type: DataTypes.DATE, allowNull: false },
    creado_en: { type: DataTypes.DATE, allowNull: false, defaultValue: DataTypes.NOW },
    actualizado_en: { type: DataTypes.DATE, allowNull: false, defaultValue: DataTypes.NOW }
}, {
    tableName: 'reservas_stock',
    timestamps: false,
    underscored: true
});

const PagoIntento = sequelize.define('PagoIntento', {
    id: { type: DataTypes.INTEGER, primaryKey: true, autoIncrement: true },
    pedido_id: { type: DataTypes.INTEGER, allowNull: false },
    proveedor: { type: DataTypes.STRING(32), allowNull: false, defaultValue: 'MERCADO_PAGO' },
    externo_id: { type: DataTypes.STRING(128), allowNull: false, unique: true },
    idempotency_key: { type: DataTypes.STRING(128), allowNull: false, unique: true },
    monto: { type: DataTypes.DECIMAL(12, 2), allowNull: false },
    moneda: { type: DataTypes.STRING(8), allowNull: false, defaultValue: 'PEN' },
    estado: { type: DataTypes.STRING(32), allowNull: false, defaultValue: 'PENDIENTE' },
    evento_ultimo_id: { type: DataTypes.STRING(128), allowNull: true },
    lease_hasta: { type: DataTypes.DATE, allowNull: true },
    creado_en: { type: DataTypes.DATE, allowNull: false, defaultValue: DataTypes.NOW },
    actualizado_en: { type: DataTypes.DATE, allowNull: false, defaultValue: DataTypes.NOW }
}, {
    tableName: 'pagos_intentos',
    timestamps: false,
    underscored: true
});

const Reembolso = sequelize.define('Reembolso', {
    id: { type: DataTypes.INTEGER, primaryKey: true, autoIncrement: true },
    pago_intento_id: { type: DataTypes.INTEGER, allowNull: false },
    pedido_id: { type: DataTypes.INTEGER, allowNull: false },
    idempotency_key: { type: DataTypes.STRING(128), allowNull: false, unique: true },
    motivo: { type: DataTypes.STRING(64), allowNull: false },
    monto: { type: DataTypes.DECIMAL(12, 2), allowNull: false },
    estado: { type: DataTypes.STRING(32), allowNull: false, defaultValue: 'AUTORIZADO' },
    externo_refund_id: { type: DataTypes.STRING(128), allowNull: true },
    intentos: { type: DataTypes.INTEGER, allowNull: false, defaultValue: 0 },
    lease_hasta: { type: DataTypes.DATE, allowNull: true },
    creado_en: { type: DataTypes.DATE, allowNull: false, defaultValue: DataTypes.NOW },
    actualizado_en: { type: DataTypes.DATE, allowNull: false, defaultValue: DataTypes.NOW }
}, {
    tableName: 'reembolsos',
    timestamps: false,
    underscored: true
});

const DocumentoFiscal = sequelize.define('DocumentoFiscal', {
    id: { type: DataTypes.INTEGER, primaryKey: true, autoIncrement: true },
    pedido_id: { type: DataTypes.INTEGER, allowNull: false },
    tipo: { type: DataTypes.STRING(16), allowNull: false },
    identidad_fiscal: { type: DataTypes.STRING(128), allowNull: false, unique: true },
    serie: { type: DataTypes.STRING(16), allowNull: true },
    numero: { type: DataTypes.STRING(32), allowNull: true },
    estado: { type: DataTypes.STRING(32), allowNull: false, defaultValue: 'PENDIENTE' },
    s3_pdf_key: { type: DataTypes.TEXT, allowNull: true },
    s3_xml_key: { type: DataTypes.TEXT, allowNull: true },
    s3_cdr_key: { type: DataTypes.TEXT, allowNull: true },
    ultimo_error: { type: DataTypes.TEXT, allowNull: true },
    intentos: { type: DataTypes.INTEGER, allowNull: false, defaultValue: 0 },
    creado_en: { type: DataTypes.DATE, allowNull: false, defaultValue: DataTypes.NOW },
    actualizado_en: { type: DataTypes.DATE, allowNull: false, defaultValue: DataTypes.NOW }
}, {
    tableName: 'documentos_fiscales',
    timestamps: false,
    underscored: true
});

const OutboxEvento = sequelize.define('OutboxEvento', {
    id: { type: DataTypes.INTEGER, primaryKey: true, autoIncrement: true },
    event_id: { type: DataTypes.STRING(128), allowNull: false, unique: true },
    destino: { type: DataTypes.STRING(32), allowNull: false },
    tipo_evento: { type: DataTypes.STRING(64), allowNull: false },
    payload: { type: DataTypes.JSONB, allowNull: false },
    estado: { type: DataTypes.STRING(24), allowNull: false, defaultValue: 'PENDIENTE' },
    intentos: { type: DataTypes.INTEGER, allowNull: false, defaultValue: 0 },
    proximo_intento_en: { type: DataTypes.DATE, allowNull: false, defaultValue: DataTypes.NOW },
    lease_hasta: { type: DataTypes.DATE, allowNull: true },
    sqs_message_id: { type: DataTypes.STRING(128), allowNull: true },
    creado_en: { type: DataTypes.DATE, allowNull: false, defaultValue: DataTypes.NOW },
    actualizado_en: { type: DataTypes.DATE, allowNull: false, defaultValue: DataTypes.NOW }
}, {
    tableName: 'outbox_eventos',
    timestamps: false,
    underscored: true
});

const Entrega = sequelize.define('Entrega', {
    id: { type: DataTypes.INTEGER, primaryKey: true, autoIncrement: true },
    pedido_id: { type: DataTypes.INTEGER, allowNull: false, unique: true },
    cliente_web_id: { type: DataTypes.INTEGER, allowNull: true },
    repartidor_id: { type: DataTypes.INTEGER, allowNull: true },
    guia_id: { type: DataTypes.INTEGER, allowNull: true },
    requiere_gre: { type: DataTypes.BOOLEAN, allowNull: false, defaultValue: false },
    gre_aceptada: { type: DataTypes.BOOLEAN, allowNull: false, defaultValue: false },
    estado: { type: DataTypes.STRING(32), allowNull: false, defaultValue: 'LISTO_PARA_DESPACHO' },
    otp_hash: { type: DataTypes.STRING(128), allowNull: true },
    otp_expira_en: { type: DataTypes.DATE, allowNull: true },
    otp_intentos: { type: DataTypes.INTEGER, allowNull: false, defaultValue: 0 },
    otp_verificado: { type: DataTypes.BOOLEAN, allowNull: false, defaultValue: false },
    evidencia_s3_key: { type: DataTypes.TEXT, allowNull: true },
    destinatario_contacto: { type: DataTypes.STRING(150), allowNull: true },
    actualizado_en: { type: DataTypes.DATE, allowNull: false, defaultValue: DataTypes.NOW }
}, {
    tableName: 'entregas',
    timestamps: false,
    underscored: true
});

const CajaSesion = sequelize.define('CajaSesion', {
    id: { type: DataTypes.INTEGER, primaryKey: true, autoIncrement: true },
    sucursal_id: { type: DataTypes.INTEGER, allowNull: false, defaultValue: 1 },
    usuario_id: { type: DataTypes.INTEGER, allowNull: false },
    monto_inicial: { type: DataTypes.DECIMAL(12, 2), allowNull: false, defaultValue: 0 },
    monto_esperado: { type: DataTypes.DECIMAL(12, 2), allowNull: false, defaultValue: 0 },
    monto_cierre: { type: DataTypes.DECIMAL(12, 2), allowNull: true },
    diferencia: { type: DataTypes.DECIMAL(12, 2), allowNull: true },
    estado: { type: DataTypes.STRING(24), allowNull: false, defaultValue: 'ABIERTA' },
    abierta_en: { type: DataTypes.DATE, allowNull: false, defaultValue: DataTypes.NOW },
    cerrada_en: { type: DataTypes.DATE, allowNull: true }
}, {
    tableName: 'cajas_sesiones',
    timestamps: false,
    underscored: true
});

const VentaPos = sequelize.define('VentaPos', {
    id: { type: DataTypes.INTEGER, primaryKey: true, autoIncrement: true },
    caja_sesion_id: { type: DataTypes.INTEGER, allowNull: false },
    sucursal_id: { type: DataTypes.INTEGER, allowNull: false, defaultValue: 1 },
    usuario_id: { type: DataTypes.INTEGER, allowNull: false },
    cliente_id: { type: DataTypes.INTEGER, allowNull: true },
    tipo_comprobante: { type: DataTypes.STRING(16), allowNull: false, defaultValue: 'BOLETA' },
    items: { type: DataTypes.JSONB, allowNull: false },
    total: { type: DataTypes.DECIMAL(12, 2), allowNull: false },
    estado: { type: DataTypes.STRING(24), allowNull: false, defaultValue: 'COMPLETADA' },
    creado_en: { type: DataTypes.DATE, allowNull: false, defaultValue: DataTypes.NOW }
}, {
    tableName: 'ventas_pos',
    timestamps: false,
    underscored: true
});

module.exports = {
    Sucursal,
    CarritoItem,
    ReservaStock,
    PagoIntento,
    Reembolso,
    DocumentoFiscal,
    OutboxEvento,
    Entrega,
    CajaSesion,
    VentaPos
};
