variable "region" {
  type    = string
  default = "nl-ams"

  validation {
    condition     = contains(["nl-ams", "fr-par", "pl-waw"], var.region)
    error_message = "EU regions only."
  }
}

variable "zone" {
  type    = string
  default = "nl-ams-1"
}

variable "state_passphrase" {
  description = "Encrypts state and plans (TF_VAR_state_passphrase). Losing it makes the state unreadable."
  type        = string
  sensitive   = true
}

variable "name" {
  description = "What the project, the registry and the container are called. A registry name is unique across all of Scaleway in the region."
  type        = string
}

variable "hostnames" {
  description = "Every hostname the site answers on. nginx.conf decides which one is the address and which ones redirect to it."
  type        = set(string)
}

variable "ready_hostnames" {
  description = "Set by the workflow: the hostnames whose DNS points at the container (ready-hostnames.sh)."
  type        = set(string)
  default     = []
}

variable "container" {
  description = "The container's size. min_scale 1 means no visitor waits for a start."
  type = object({
    cpu_limit = optional(number, 70) # thousandths of a vCPU
    memory_mb = optional(number, 128)
    min_scale = optional(number, 1)
    max_scale = optional(number, 2)
  })
  default = {}

  validation {
    condition     = var.container.min_scale <= var.container.max_scale
    error_message = "min_scale cannot exceed max_scale."
  }
}
