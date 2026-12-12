-- ─────────────────────────────────────────────────────────────────────────────
-- backend/db/postgres/v6_async_tables.sql
-- Tablas operativas para las 8 Lambdas V6 (L01-L08):
--   pagos_intentos, reservas_stock, reembolsos, documentos_fiscales, outbox_eventos
-- Idempotente: seguro de ejecutar multiples veces.
-- ─────────────────────────────────────────────────────────────────────────────

CREATE TABLE IF NOT EXISTS reservas_stock (
    id              BIGSERIAL PRIMARY KEY,
    pedido_id       BIGINT NOT NULL,
    sucursal_id     BIGINT NOT NULL DEFAULT 1,
    producto_id     BIGINT NOT NULL,
    cantidad        NUMERIC(12, 3) NOT NULL CHECK (cantidad > 0),
    estado          VARCHAR(24) NOT NULL DEFAULT 'ACTIVA', -- ACTIVA, CONFIRMADA, EXPIRADA, LIBERADA
    expira_en       TIMESTAMPTZ NOT NULL,
    creado_en       TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    actualizado_en  TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_reservas_stock_expiracion
    ON reservas_stock (estado, expira_en);

CREATE TABLE IF NOT EXISTS pagos_intentos (
    id                  BIGSERIAL PRIMARY KEY,
    pedido_id           BIGINT NOT NULL,
    proveedor           VARCHAR(32) NOT NULL DEFAULT 'MERCADO_PAGO',
    externo_id          VARCHAR(128) NOT NULL UNIQUE,
    idempotency_key     VARCHAR(128) NOT NULL UNIQUE,
    monto               NUMERIC(12, 2) NOT NULL CHECK (monto >= 0),
    moneda              VARCHAR(8) NOT NULL DEFAULT 'PEN',
    estado              VARCHAR(32) NOT NULL DEFAULT 'PENDIENTE', -- PENDIENTE, INCIERTO, APROBADO, RECHAZADO, REEMBOLSADO
    evento_ultimo_id    VARCHAR(128),
    lease_hasta         TIMESTAMPTZ,
    creado_en           TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    actualizado_en      TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_pagos_intentos_conciliacion
    ON pagos_intentos (estado, lease_hasta, creado_en);

CREATE TABLE IF NOT EXISTS reembolsos (
    id                  BIGSERIAL PRIMARY KEY,
    pago_intento_id     BIGINT NOT NULL REFERENCES pagos_intentos(id),
    pedido_id           BIGINT NOT NULL,
    idempotency_key     VARCHAR(128) NOT NULL UNIQUE,
    motivo              VARCHAR(64) NOT NULL, -- PAGO_EXCEDENTE, SIN_STOCK, DEVOLUCION_AUTORIZADA
    monto               NUMERIC(12, 2) NOT NULL CHECK (monto > 0),
    estado              VARCHAR(32) NOT NULL DEFAULT 'AUTORIZADO', -- AUTORIZADO, EN_PROCESO, COMPLETADO, FALLIDO
    externo_refund_id   VARCHAR(128),
    intentos            INTEGER NOT NULL DEFAULT 0,
    lease_hasta         TIMESTAMPTZ,
    creado_en           TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    actualizado_en      TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_reembolsos_pendientes
    ON reembolsos (estado, lease_hasta, creado_en);

CREATE TABLE IF NOT EXISTS documentos_fiscales (
    id                  BIGSERIAL PRIMARY KEY,
    pedido_id           BIGINT NOT NULL,
    tipo                VARCHAR(16) NOT NULL, -- BOLETA, FACTURA, GRE, NOTA_CREDITO
    identidad_fiscal    VARCHAR(128) NOT NULL UNIQUE, -- clave unica de negocio para evitar duplicados
    serie               VARCHAR(16),
    numero              VARCHAR(32),
    estado              VARCHAR(32) NOT NULL DEFAULT 'PENDIENTE', -- PENDIENTE, INCIERTO, ACEPTADO, RECHAZADO
    s3_pdf_key          TEXT,
    s3_xml_key          TEXT,
    s3_cdr_key          TEXT,
    ultimo_error        TEXT,
    intentos            INTEGER NOT NULL DEFAULT 0,
    creado_en           TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    actualizado_en      TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_documentos_fiscales_conciliacion
    ON documentos_fiscales (estado, tipo, creado_en);

CREATE TABLE IF NOT EXISTS outbox_eventos (
    id                  BIGSERIAL PRIMARY KEY,
    event_id            VARCHAR(128) NOT NULL UNIQUE,
    destino             VARCHAR(32) NOT NULL, -- COMPROBANTES, NOTIFICACIONES
    tipo_evento         VARCHAR(64) NOT NULL,
    payload             JSONB NOT NULL,
    estado              VARCHAR(24) NOT NULL DEFAULT 'PENDIENTE', -- PENDIENTE, REINTENTO, PUBLICADO, FALLIDO
    intentos            INTEGER NOT NULL DEFAULT 0,
    proximo_intento_en  TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    lease_hasta         TIMESTAMPTZ,
    sqs_message_id      VARCHAR(128),
    creado_en           TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    actualizado_en      TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_outbox_eventos_pendientes
    ON outbox_eventos (estado, proximo_intento_en, lease_hasta);

CREATE TABLE IF NOT EXISTS sucursales (
    id          BIGSERIAL PRIMARY KEY,
    codigo      VARCHAR(32) NOT NULL UNIQUE,
    nombre      VARCHAR(150) NOT NULL,
    direccion   VARCHAR(255),
    activa      BOOLEAN NOT NULL DEFAULT TRUE
);

CREATE TABLE IF NOT EXISTS carrito_items (
    id              BIGSERIAL PRIMARY KEY,
    cliente_web_id  BIGINT NOT NULL,
    producto_id     BIGINT NOT NULL,
    cantidad        NUMERIC(12, 3) NOT NULL CHECK (cantidad > 0),
    actualizado_en  TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    UNIQUE (cliente_web_id, producto_id)
);

CREATE TABLE IF NOT EXISTS entregas (
    id                    BIGSERIAL PRIMARY KEY,
    pedido_id             BIGINT NOT NULL UNIQUE,
    cliente_web_id        BIGINT,
    repartidor_id         BIGINT,
    guia_id               BIGINT,
    requiere_gre          BOOLEAN NOT NULL DEFAULT FALSE,
    gre_aceptada          BOOLEAN NOT NULL DEFAULT FALSE,
    estado                VARCHAR(32) NOT NULL DEFAULT 'LISTO_PARA_DESPACHO',
    otp_hash              VARCHAR(128),
    otp_expira_en         TIMESTAMPTZ,
    otp_intentos          INTEGER NOT NULL DEFAULT 0,
    otp_verificado        BOOLEAN NOT NULL DEFAULT FALSE,
    evidencia_s3_key      TEXT,
    destinatario_contacto VARCHAR(150),
    actualizado_en        TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS cajas_sesiones (
    id              BIGSERIAL PRIMARY KEY,
    sucursal_id     BIGINT NOT NULL DEFAULT 1,
    usuario_id      BIGINT NOT NULL,
    monto_inicial   NUMERIC(12, 2) NOT NULL DEFAULT 0,
    monto_esperado  NUMERIC(12, 2) NOT NULL DEFAULT 0,
    monto_cierre    NUMERIC(12, 2),
    diferencia      NUMERIC(12, 2),
    estado          VARCHAR(24) NOT NULL DEFAULT 'ABIERTA',
    abierta_en      TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    cerrada_en      TIMESTAMPTZ
);

CREATE TABLE IF NOT EXISTS ventas_pos (
    id               BIGSERIAL PRIMARY KEY,
    caja_sesion_id   BIGINT NOT NULL REFERENCES cajas_sesiones(id),
    sucursal_id      BIGINT NOT NULL DEFAULT 1,
    usuario_id       BIGINT NOT NULL,
    cliente_id       BIGINT,
    tipo_comprobante VARCHAR(16) NOT NULL DEFAULT 'BOLETA',
    items            JSONB NOT NULL,
    total            NUMERIC(12, 2) NOT NULL CHECK (total >= 0),
    estado           VARCHAR(24) NOT NULL DEFAULT 'COMPLETADA',
    creado_en        TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
