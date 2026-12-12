# ─────────────────────────────────────────────────────────────────────────────
# iac/cdn.tf  —  BembaFarma V3
# 1 distribución CloudFront con behaviors: /* · /interno/* · /documentos-*/*
# OAC para los 3 buckets S3 · WAF Global · Logging
# ─────────────────────────────────────────────────────────────────────────────

# ─── ORIGIN ACCESS CONTROLS (OAC) ────────────────────────────────────────────

resource "aws_cloudfront_origin_access_control" "web_ecommerce" {
  name                              = "${local.name}-oac-web-ecommerce"
  description                       = "OAC para S3 web e-commerce"
  origin_access_control_origin_type = "s3"
  signing_behavior                  = "always"
  signing_protocol                  = "sigv4"
}

resource "aws_cloudfront_origin_access_control" "web_interno" {
  name                              = "${local.name}-oac-web-interno"
  description                       = "OAC para S3 web interno"
  origin_access_control_origin_type = "s3"
  signing_behavior                  = "always"
  signing_protocol                  = "sigv4"
}

resource "aws_cloudfront_origin_access_control" "docs" {
  name                              = "${local.name}-oac-docs"
  description                       = "OAC para S3 documentos privados"
  origin_access_control_origin_type = "s3"
  signing_behavior                  = "always"
  signing_protocol                  = "sigv4"
}


variable "cloudfront_signing_public_key_pem" {
  description = "Clave publica PEM de verificacion de URLs CloudFront; la clave privada se almacena fuera de Terraform."
  type        = string
  default     = null
  nullable    = true
  validation {
    condition     = var.cloudfront_signing_public_key_pem == null ? true : can(regex("^-----BEGIN PUBLIC KEY-----\\r?\\n[A-Za-z0-9+/=\\r\\n]+\\r?\\n-----END PUBLIC KEY-----$", trimspace(var.cloudfront_signing_public_key_pem)))
    error_message = "Introduzca una clave publica PEM con cabeceras PUBLIC KEY."
  }
}
resource "aws_cloudfront_public_key" "documents" {
  count       = var.cloudfront_signing_public_key_pem == null ? 0 : 1
  name        = "${local.name}-documents"
  encoded_key = var.cloudfront_signing_public_key_pem
}
resource "aws_cloudfront_key_group" "documents" {
  count = var.cloudfront_signing_public_key_pem == null ? 0 : 1
  name  = "${local.name}-documents"
  items = [aws_cloudfront_public_key.documents[0].id]
}
resource "aws_secretsmanager_secret" "cloudfront_signing" {
  #checkov:skip=CKV2_AWS_57:Clave de firma CloudFront cargada y rotada operativamente fuera de Terraform
  name                    = "${local.name}/cloudfront/signing-key"
  description             = "Clave privada para firma de URLs CloudFront, cargada fuera de Terraform"
  kms_key_id              = aws_kms_key.main.arn
  recovery_window_in_days = 30

  dynamic "replica" {
    for_each = var.enable_dr_replicas ? [1] : []
    content {
      region     = "us-west-2"
      kms_key_id = aws_kms_key.dr[0].arn
    }
  }
}
# La funcion transforma solo rutas web sin extension; nunca intercepta documentos.
resource "aws_cloudfront_function" "spa_rewrite" {
  name    = "${local.name}-spa-rewrite"
  runtime = "cloudfront-js-2.0"
  publish = true
  code    = <<-JS
    function handler(event) {
      var request = event.request;
      var uri = request.uri;
      if (uri === '/interno' || uri === '/interno/') {
        request.uri = '/interno/index.html';
      } else if (uri.startsWith('/interno/') && uri.substring(uri.lastIndexOf('/') + 1).indexOf('.') === -1) {
        request.uri = '/interno/index.html';
      } else if (!uri.startsWith('/interno/') && uri.substring(uri.lastIndexOf('/') + 1).indexOf('.') === -1) {
        request.uri = '/index.html';
      }
      return request;
    }
  JS
}

resource "aws_cloudfront_function" "deny_documents" {
  name    = "${local.name}-deny-documents"
  runtime = "cloudfront-js-2.0"
  publish = true
  code    = <<-JS
    function handler(event) {
      return { statusCode: 403, statusDescription: 'Forbidden' };
    }
  JS
}

# Las rutas publicas de documentos no existen como claves en S3: se quita el
# prefijo de ruta para llegar a comprobantes/, guias/, evidencias/ o fichas/.
resource "aws_cloudfront_function" "docs_rewrite" {
  name    = "${local.name}-docs-rewrite"
  runtime = "cloudfront-js-2.0"
  publish = true
  code    = <<-JS
    function handler(event) {
      var request = event.request;
      request.uri = request.uri.replace(/^\/(docs\/(clientes|gestion)|documentos-(clientes|internos))(?=\/)/, '');
      return request;
    }
  JS
}

resource "aws_cloudfront_response_headers_policy" "security_headers" {
  name    = "${local.name}-security-headers"
  comment = "Cabeceras de seguridad HTTP para SPA e-commerce, interno y documentos (CKV2_AWS_32)"

  security_headers_config {
    content_type_options {
      override = true
    }

    frame_options {
      frame_option = "DENY"
      override     = true
    }

    referrer_policy {
      referrer_policy = "strict-origin-when-cross-origin"
      override        = true
    }

    strict_transport_security {
      access_control_max_age_sec = 31536000
      include_subdomains         = true
      preload                    = true
      override                   = true
    }

    xss_protection {
      mode_block = true
      protection = true
      override   = true
    }
  }
}

# ─── CLOUDFRONT DISTRIBUTION ─────────────────────────────────────────────────

resource "aws_cloudfront_distribution" "main" {
  #checkov:skip=CKV_AWS_174:Certificado predeterminado de CloudFront mientras domain_name este vacio; configurar ACM + TLSv1.2_2021 al definir dominio
  #checkov:skip=CKV2_AWS_42:Certificado predeterminado de CloudFront mientras no exista dominio Route 53/ACM asignado
  #checkov:skip=CKV_AWS_310:Origin failover no requerido en distribucion SPA de demo; S3 tiene durabilidad multi-AZ
  #checkov:skip=CKV_AWS_374:Sin geo-restriction rigida por diseno comercial; acceso controlado por WAF y Cognito
  #checkov:skip=CKV2_AWS_47:Falso positivo Checkov; aws_wafv2_web_acl.global ya aplica AWSManagedRulesKnownBadInputsRuleSet sin exclusiones
  enabled             = true
  is_ipv6_enabled     = true
  comment             = "BembaFarma V3 — distribución única con múltiples behaviors"
  default_root_object = "index.html"
  price_class         = "PriceClass_100" # US + Europa + Asia (candidato)

  # WAF Global (Checkov CKV2_AWS_86)
  web_acl_id = aws_wafv2_web_acl.global.arn

  # Logging de acceso
  logging_config {
    bucket          = aws_s3_bucket.logs.bucket_domain_name
    prefix          = "cloudfront/"
    include_cookies = false
  }

  # ─── ORÍGENES ──────────────────────────────────────────────────────────────

  # Origen 1: S3 web e-commerce (default)
  origin {
    domain_name              = aws_s3_bucket.web_ecommerce.bucket_regional_domain_name
    origin_id                = "s3-web-ecommerce"
    origin_access_control_id = aws_cloudfront_origin_access_control.web_ecommerce.id
  }

  # Origen 2: S3 web interno
  origin {
    domain_name              = aws_s3_bucket.web_interno.bucket_regional_domain_name
    origin_id                = "s3-web-interno"
    origin_access_control_id = aws_cloudfront_origin_access_control.web_interno.id
  }

  # Origen 3: S3 documentos privados
  origin {
    domain_name              = aws_s3_bucket.docs.bucket_regional_domain_name
    origin_id                = "s3-docs"
    origin_access_control_id = aws_cloudfront_origin_access_control.docs.id
  }

  # ─── BEHAVIOR DEFAULT: /* → S3 web e-commerce ─────────────────────────────

  default_cache_behavior {
    target_origin_id           = "s3-web-ecommerce"
    viewer_protocol_policy     = "redirect-to-https" # Checkov CKV_AWS_86
    allowed_methods            = ["GET", "HEAD", "OPTIONS"]
    cached_methods             = ["GET", "HEAD"]
    compress                   = true
    response_headers_policy_id = aws_cloudfront_response_headers_policy.security_headers.id

    function_association {
      event_type   = "viewer-request"
      function_arn = aws_cloudfront_function.spa_rewrite.arn
    }

    forwarded_values {
      query_string = false
      cookies { forward = "none" }
    }

    # SPA — el viewer-request reescribe rutas de navegacion al index.
    min_ttl     = 0
    default_ttl = 86400
    max_ttl     = 31536000
  }

  # ─── BEHAVIOR: /interno → S3 web interno ────────────────────────────────

  ordered_cache_behavior {
    path_pattern           = "/interno"
    target_origin_id       = "s3-web-interno"
    viewer_protocol_policy = "redirect-to-https"
    allowed_methods        = ["GET", "HEAD", "OPTIONS"]
    cached_methods         = ["GET", "HEAD"]
    compress               = true

    response_headers_policy_id = aws_cloudfront_response_headers_policy.security_headers.id

    function_association {
      event_type   = "viewer-request"
      function_arn = aws_cloudfront_function.spa_rewrite.arn
    }

    forwarded_values {
      query_string = false
      cookies { forward = "none" }
    }

    min_ttl     = 0
    default_ttl = 86400
    max_ttl     = 31536000
  }

  # ─── BEHAVIOR: /interno/* → S3 web interno ────────────────────────────────

  ordered_cache_behavior {
    path_pattern           = "/interno/*"
    target_origin_id       = "s3-web-interno"
    viewer_protocol_policy = "redirect-to-https"
    allowed_methods        = ["GET", "HEAD", "OPTIONS"]
    cached_methods         = ["GET", "HEAD"]
    compress               = true

    response_headers_policy_id = aws_cloudfront_response_headers_policy.security_headers.id

    function_association {
      event_type   = "viewer-request"
      function_arn = aws_cloudfront_function.spa_rewrite.arn
    }

    forwarded_values {
      query_string = false
      cookies { forward = "none" }
    }

    min_ttl     = 0
    default_ttl = 86400
    max_ttl     = 31536000
  }

  # Las rutas actuales y las heredadas comparten la misma proteccion.
  dynamic "ordered_cache_behavior" {
    for_each = [
      "/docs/clientes",
      "/docs/clientes/*",
      "/docs/gestion",
      "/docs/gestion/*",
      "/documentos-clientes",
      "/documentos-clientes/*",
      "/documentos-internos",
      "/documentos-internos/*"
    ]
    content {
      path_pattern               = ordered_cache_behavior.value
      target_origin_id           = "s3-docs"
      viewer_protocol_policy     = "redirect-to-https"
      allowed_methods            = ["GET", "HEAD"]
      cached_methods             = ["GET", "HEAD"]
      compress                   = true
      response_headers_policy_id = aws_cloudfront_response_headers_policy.security_headers.id
      trusted_key_groups         = var.cloudfront_signing_public_key_pem == null ? [] : [aws_cloudfront_key_group.documents[0].id]

      function_association {
        event_type   = "viewer-request"
        function_arn = var.cloudfront_signing_public_key_pem == null ? aws_cloudfront_function.deny_documents.arn : aws_cloudfront_function.docs_rewrite.arn
      }
      forwarded_values {
        query_string = false
        cookies { forward = "none" }
      }
      min_ttl     = 0
      default_ttl = 0
      max_ttl     = 0
    }
  }

  # ─── GEO RESTRICTION ──────────────────────────────────────────────────────

  restrictions {
    geo_restriction {
      restriction_type = "none"
    }
  }

  # ─── TLS ──────────────────────────────────────────────────────────────────

  viewer_certificate {
    cloudfront_default_certificate = true # Cambiar por ACM si hay dominio
    # acm_certificate_arn      = var.acm_cert_arn
    # ssl_support_method       = "sni-only"
    # minimum_protocol_version = "TLSv1.2_2021"
  }

  tags = { Name = "${local.name}-cloudfront" }

  # Dependencias explícitas
  depends_on = [
    aws_wafv2_web_acl.global,
    aws_s3_bucket.web_ecommerce,
    aws_s3_bucket.web_interno,
    aws_s3_bucket.docs
  ]
}

# ─── BUCKET POLICY WEB ECOMMERCE — solo OAC ───────────────────────────────────

resource "aws_s3_bucket_policy" "web_ecommerce" {
  bucket = aws_s3_bucket.web_ecommerce.id
  policy = data.aws_iam_policy_document.web_ecommerce_bucket.json
}

data "aws_iam_policy_document" "web_ecommerce_bucket" {
  statement {
    sid       = "DenyNonTLS"
    effect    = "Deny"
    actions   = ["s3:*"]
    resources = [aws_s3_bucket.web_ecommerce.arn, "${aws_s3_bucket.web_ecommerce.arn}/*"]
    principals {
      type        = "*"
      identifiers = ["*"]
    }
    condition {
      test     = "Bool"
      variable = "aws:SecureTransport"
      values   = ["false"]
    }
  }
  statement {
    sid       = "AllowCloudFrontOAC"
    effect    = "Allow"
    actions   = ["s3:GetObject"]
    resources = ["${aws_s3_bucket.web_ecommerce.arn}/*"]
    principals {
      type        = "Service"
      identifiers = ["cloudfront.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "AWS:SourceArn"
      values   = [aws_cloudfront_distribution.main.arn]
    }
  }
}

# ─── BUCKET POLICY WEB INTERNO — solo OAC ────────────────────────────────────

resource "aws_s3_bucket_policy" "web_interno" {
  bucket = aws_s3_bucket.web_interno.id
  policy = data.aws_iam_policy_document.web_interno_bucket.json
}

data "aws_iam_policy_document" "web_interno_bucket" {
  statement {
    sid       = "DenyNonTLS"
    effect    = "Deny"
    actions   = ["s3:*"]
    resources = [aws_s3_bucket.web_interno.arn, "${aws_s3_bucket.web_interno.arn}/*"]
    principals {
      type        = "*"
      identifiers = ["*"]
    }
    condition {
      test     = "Bool"
      variable = "aws:SecureTransport"
      values   = ["false"]
    }
  }
  statement {
    sid       = "AllowCloudFrontOAC"
    effect    = "Allow"
    actions   = ["s3:GetObject"]
    resources = ["${aws_s3_bucket.web_interno.arn}/*"]
    principals {
      type        = "Service"
      identifiers = ["cloudfront.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "AWS:SourceArn"
      values   = [aws_cloudfront_distribution.main.arn]
    }
  }
}
