output "endpoint" {
  value = trimsuffix(trimprefix(scaleway_container.this.public_endpoint, "https://"), "/")
}

output "hostnames" {
  value = { for h in var.hostnames : h => contains(var.ready_hostnames, h) ? "added" : "waiting for DNS" }
}
