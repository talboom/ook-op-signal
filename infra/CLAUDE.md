# infra (the infrastructure as code)

What this website runs on, as OpenTofu: one Scaleway project with an image registry and one container (nginx, `Dockerfile` in the root). A small version of Otis's and NowNextLater's `infra/`: no database, no network, no configuration secret. `docs/DEPLOYMENT.md` is how to use it.

```
infra/
├── site/      the registry, the container's shape, its domains
├── env/       production.tfvars (name, hostnames), the state bucket, smoke.txt (what the image must answer)
└── scripts/
    ├── bootstrap.sh         run once by a person: project, state bucket, identities, GitHub secrets
    ├── tofu.sh              every tofu call goes through here
    ├── plan.sh              plan, then plan-guard.sh judges it
    ├── ready-hostnames.sh   which hostnames have DNS that points here
    ├── check-hcl.sh         the rails below, pinned in the HCL
    ├── smoke.sh             run the image and ask it what smoke.txt lists
    ├── release.sh           the image onto the container, proven or put back
    └── next-steps.sh        the DNS table in the run's summary
```

**talboom-eu and ook-op-signal share `site/`, `scripts/` and this file word for word.** Only `env/` differs. A fix in one goes to the other.

## Two writers, never on the same attribute

The deploy (`release.sh`) owns the container's image and port. This code owns that it exists, its size, scale, probe and domains, and ignores the other two.

## The rails

1. **`prevent_destroy` on everything.** A new container has a new address, and DNS points at the old one.
2. **The plan guard** refuses any delete or replace, and any change that takes an address offline. For a change you do intend, name its address in the run's `allow` input. A delete also needs `prevent_destroy` removed in a pull request.
3. **No credential in the code or the state.** `bootstrap.sh` makes the keys.
4. **State and plans are encrypted** before they leave the runner. Losing `TOFU_STATE_PASSPHRASE` makes the state unreadable.
5. **The provider is pinned** to one version and its checksum.

## Things that are easy to get wrong

- **A hostname is added only after its DNS points at the container**; Scaleway refuses it earlier. Hence apply, DNS, apply.
- **A bare domain needs an ALIAS record** (or CNAME flattening), never a CNAME: a CNAME there would push out the domain's email records.
- **A new hostname goes in two files**: `env/production.tfvars` and, as a redirect, `nginx.conf`.
- **`liveness_probe`, never `health_check`**: the provider panics on the second.
