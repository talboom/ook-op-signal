# Deploying ook-op-signal

The site runs on Scaleway as one container. The first time takes four steps; after that a deploy is one click, or none.

## 1. Bootstrap (once, on your own computer)

You need `scw`, `gh`, `jq` and `openssl`, and to be the owner of the Scaleway organization and an admin of the repository.

```bash
scw init
gh auth login
infra/scripts/bootstrap.sh
```

It makes the Scaleway project `ook-op-signal`, the bucket for the infrastructure state, two limited identities with their keys, and the GitHub environments `infra` and `production`. At the end it prints the **state passphrase** once. Save it in your password manager. Running it again is safe.

## 2. Infrastructure and the first deploy

On GitHub > Actions, from `main`:

1. **Infrastructure** > Run workflow > `apply`. It makes the registry and the container. Its summary ends with a table of DNS records.
2. **Deploy** > Run workflow. Its summary has the container's own address: open it and check the site.

Visitors still see the old hosting.

## 3. DNS

Publish the records from the table, in place of the A, AAAA or CNAME records with the same names. **Leave every other record alone.** The two domains may each have their own records.

If your DNS provider has no ALIAS record or CNAME flattening for the bare domain, move the domain's DNS to Scaleway first. Copy every record before you change the nameservers.

Lower the TTL of the old records to 5 minutes a day earlier. That keeps the switch short.

## 4. Infrastructure > `apply`, once more

Do this as soon as DNS answers with the new records. It adds the hostnames, and Scaleway makes their certificates. **Between step 3 and the end of this one, visitors can see an error**, usually for a few minutes, so do them together. To go back, restore the old DNS records.

Keep the old hosting until https://ookopsignal.eu has worked for a week.

## Everyday things

| To | Do |
| --- | --- |
| deploy on every merge | Settings > Secrets and variables > Actions > Variables: `DEPLOY_ENABLED` = `true` |
| go back to an earlier release | Run **Deploy** with that commit in `sha` |
| change the container's size | Edit `infra/env/production.tfvars` in a pull request, merge, run **Infrastructure** > `apply` |
| try the image yourself | `docker build -t site . && docker run --rm -p 8080:8080 site` |

## The visit counter

`analytics.php` needs PHP and MySQL, and does not run here. The container answers its address with nothing (204), so the pages work and nothing is counted. The file stays in the repository for the old hosting. Export the old numbers before you close that.
