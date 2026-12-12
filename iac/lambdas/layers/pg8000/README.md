# Lambda Layer `pg8000` (Python 3.12)

Layer compartida para las 7 Lambdas SQL (`L01`, `L02`, `L03`, `L05`, `L06`, `L07`, `L08`). `L04` no la adjunta porque no usa PostgreSQL ni VPC.

`pg8000` y sus dependencias (`scramp`, `asn1crypto`, `python-dateutil`, `six`) son **100% Python puro** (sin binarios compilados), por lo que el paquete funciona igual en `x86_64` y `arm64`.

## Construcción local (antes de `terraform plan` / `apply`)

```bash
python3 -m pip install --no-compile --upgrade \
  -r iac/lambdas/layers/pg8000/requirements.txt \
  -t iac/lambdas/layers/pg8000/python
```

Los workflows de GitHub Actions (`ci-iac.yml`, `deploy-staging-backend.yml`, `deploy-production-backend.yml`) ejecutan este paso automáticamente antes de empaquetar con `data.archive_file.pg8000_layer`.
