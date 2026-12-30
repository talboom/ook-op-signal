# Everything a static site stands on: the image registry, one container and its
# domains. infra/CLAUDE.md is the design.

terraform {
  required_version = ">= 1.11.0, < 2.0.0"

  required_providers {
    scaleway = {
      source = "scaleway/scaleway"
      # Exact: how this provider treats an image differs between minors.
      version = "= 2.94.1"
    }
  }

  backend "s3" {}

  # Encrypted on the runner, before anything is uploaded. Losing the passphrase loses the state.
  encryption {
    key_provider "pbkdf2" "state" {
      passphrase = var.state_passphrase
    }
    method "aes_gcm" "state" {
      keys = key_provider.pbkdf2.state
    }
    state {
      method   = method.aes_gcm.state
      enforced = true
    }
    plan {
      method   = method.aes_gcm.state
      enforced = true
    }
  }
}

provider "scaleway" {
  region = var.region
  zone   = var.zone
}
