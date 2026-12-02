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

# ─── CLOUDFRONT DISTRIBUTION ─────────────────────────────────────────────────

resource "aws_cloudfront_distribution" "main" {
  enabled             = true
  is_ipv6_enabled     = true
  comment             = "BembaFarma V3 — distribución única con múltiples behaviors"
  default_root_object = "index.html"
  price_class         = "PriceClass_100"  # US + Europa + Asia (candidato)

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
    target_origin_id       = "s3-web-ecommerce"
    viewer_protocol_policy = "redirect-to-https"   # Checkov CKV_AWS_86
    allowed_methods        = ["GET", "HEAD", "OPTIONS"]
    cached_methods         = ["GET", "HEAD"]
    compress               = true

    forwarded_values {
      query_string = false
      cookies { forward = "none" }
    }

    # SPA — redirigir rutas no encontradas al index.html (manejado por error_response)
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

    forwarded_values {
      query_string = false
      cookies { forward = "none" }
    }

    min_ttl     = 0
    default_ttl = 86400
    max_ttl     = 31536000
  }

  # ─── BEHAVIOR: /documentos-clientes/* → S3 docs (OAC, firmado) ────────────

  ordered_cache_behavior {
    path_pattern           = "/documentos-clientes/*"
    target_origin_id       = "s3-docs"
    viewer_protocol_policy = "redirect-to-https"
    allowed_methods        = ["GET", "HEAD"]
    cached_methods         = ["GET", "HEAD"]
    compress               = true

    forwarded_values {
      query_string = false
      cookies { forward = "none" }
    }

    # Documentos privados no deben cachearse en edge sin firma
    min_ttl     = 0
    default_ttl = 0
    max_ttl     = 0
  }

  # ─── BEHAVIOR: /documentos-internos/* → S3 docs (OAC, firmado, WAF) ───────

  ordered_cache_behavior {
    path_pattern           = "/documentos-internos/*"
    target_origin_id       = "s3-docs"
    viewer_protocol_policy = "redirect-to-https"
    allowed_methods        = ["GET", "HEAD"]
    cached_methods         = ["GET", "HEAD"]
    compress               = true

    forwarded_values {
      query_string = false
      cookies { forward = "none" }
    }

    min_ttl     = 0
    default_ttl = 0
    max_ttl     = 0
  }

  # ─── SPA FALLBACK (404 → index.html) ──────────────────────────────────────

  custom_error_response {
    error_code            = 404
    response_code         = 200
    response_page_path    = "/index.html"
    error_caching_min_ttl = 0
  }

  custom_error_response {
    error_code            = 403
    response_code         = 200
    response_page_path    = "/index.html"
    error_caching_min_ttl = 0
  }

  # ─── GEO RESTRICTION ──────────────────────────────────────────────────────

  restrictions {
    geo_restriction {
      restriction_type = "none"
    }
  }

  # ─── TLS ──────────────────────────────────────────────────────────────────

  viewer_certificate {
    cloudfront_default_certificate = true   # Cambiar por ACM si hay dominio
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
    sid     = "DenyNonTLS"
    effect  = "Deny"
    actions = ["s3:*"]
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
    sid     = "AllowCloudFrontOAC"
    effect  = "Allow"
    actions = ["s3:GetObject"]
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
    sid     = "DenyNonTLS"
    effect  = "Deny"
    actions = ["s3:*"]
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
    sid     = "AllowCloudFrontOAC"
    effect  = "Allow"
    actions = ["s3:GetObject"]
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
