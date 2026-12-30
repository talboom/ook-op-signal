resource "scaleway_registry_namespace" "this" {
  name        = var.name
  description = "Container images of ${var.name}"
  is_public   = false

  lifecycle {
    prevent_destroy = true
  }
}

resource "scaleway_container_namespace" "this" {
  name        = var.name
  description = "The website ${var.name}"

  lifecycle {
    prevent_destroy = true
  }
}

# Two writers, never on the same attribute. This owns the container's shape; the
# deploy (release.sh) owns its image and port, which are therefore ignored here.
# Any update from here still rolls the container.
resource "scaleway_container" "this" {
  namespace_id = scaleway_container_namespace.this.id
  name         = var.name
  description  = "The website, served by nginx"

  cpu_limit          = var.container.cpu_limit
  memory_limit_bytes = var.container.memory_mb * 1000000
  min_scale          = var.container.min_scale
  max_scale          = var.container.max_scale
  timeout            = 60

  privacy                = "public"
  protocol               = "http1"
  sandbox                = "v2"
  https_connections_only = true

  # Never `health_check`: the provider panics when it creates a container with one.
  liveness_probe {
    http {
      path = "/health"
    }
    interval          = "10s"
    timeout           = "5s"
    failure_threshold = 6
  }

  # A placeholder that answers 200 everywhere, until the first deploy.
  image = "docker.io/traefik/whoami:v1.12.0"
  port  = 80

  lifecycle {
    prevent_destroy = true
    ignore_changes = [
      image,
      registry_image,
      registry_sha256,
      port,
      environment_variables,
      secret_environment_variables,
    ]
  }
}

# Scaleway refuses a domain whose DNS does not point at the container yet, so
# the workflow adds each hostname once DNS says it does.
resource "scaleway_container_domain" "this" {
  for_each = setintersection(var.hostnames, var.ready_hostnames)

  container_id = scaleway_container.this.id
  hostname     = each.value

  lifecycle {
    prevent_destroy = true
  }
}
