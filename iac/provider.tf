terraform {
  required_version = ">= 1.6.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
    archive = {
      source  = "hashicorp/archive"
      version = "~> 2.0"
    }
  }

  backend "s3" {}
}

provider "aws" {
  region = var.aws_region

  default_tags {
    tags = {
      Project     = "bembafarma"
      Environment = var.environment
      ManagedBy   = "Terraform"
    }
  }
}


provider "aws" {
  alias  = "dr"
  region = "us-west-2"

  default_tags {
    tags = {
      Project     = "bembafarma"
      Environment = var.environment
      ManagedBy   = "Terraform"
    }
  }
}

# Requerido por AWS para WAFv2 scope CLOUDFRONT y sus logs (siempre en us-east-1)
provider "aws" {
  alias  = "us_east_1"
  region = "us-east-1"

  default_tags {
    tags = {
      Project     = "bembafarma"
      Environment = var.environment
      ManagedBy   = "Terraform"
    }
  }
}
