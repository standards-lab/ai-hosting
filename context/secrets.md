# Secrets

ai-hosting's development-time secrets follow the [development-secrets
principle](https://github.com/standards-lab/architecture/blob/main/principles/development-secrets.md),
which holds the convention and every procedure. The [README](../README.md#secrets) lists the
secrets and recipients. What follows is ai-hosting's own.

- `AZURE_FOUNDRY_KEY` is the Azure AI Foundry account's key and `AZURE_FOUNDRY_ACCOUNT` its resource
  name; the [gateway](gateway.md)'s overflow and its `frontier` alias use both. [Replacing the
  Foundry key](../docs/gateway.md#replacing-the-foundry-key) gives the steps for a new key.
- `AI_GATEWAY_TOKEN` is ai-hosting's own gateway key, consumer `ai-hosting` in the bulk class,
  issued by `hosting key issue` for the bulk class's checks and upgrade measures
  ([gateway document](../docs/gateway.md#keys)).
- `GATEWAY_UI_PASSWORD` is the password of Torii's UI, and `GRAFANA_ADMIN_PASSWORD` is Grafana's. The
  user of each is `admin`. The gateway document gives [the commands to read, set, and change
  one](../docs/gateway.md#reading-setting-and-changing-the-passwords).
- Three verbs call fnox, and the suite has no `secrets` group:
  - `hosting gateway up` reads the Foundry key and account and the two passwords from ai-hosting's
    `fnox.toml`. The [gateway document](../docs/gateway.md#secrets-and-postgres) says how each
    reaches Grafana or Torii, the workspace's agentgateway deployment, with no secret in the
    rendered config.
  - `hosting gateway smoke` reads `AI_GATEWAY_TOKEN` from the same file.
  - `hosting key issue` writes an issued key into the consumer repository's own `fnox.toml`, under
    the variable its `--variable` names. ai-hosting commits only the key's SHA-256, class, and
    aliases ([gateway document](../docs/gateway.md#keys)).
- `scripts/lint-secrets.sh` is the principle's `lint-secrets`. go-ai, docinfer, and
  spike-go-harness carry copies that differ only in their `See` line. capstone-bunrei,
  capstone-mikoshi, and capstone-data-intelligence carry the same rules in
  `scripts/check/secrets.sh`. Rejected: one tool over fnox to lint, re-key, and rotate all seven
  repositories, since fnox does the re-key itself, and three age keys in seven configs don't justify
  a tool to maintain.
- Azurite's well-known key, MinIO's admin/secret, Postgres's "app", go-web-service's
  `secrets.example.json`, and the gateway's Postgres credential, `agentgateway`, are published
  development credentials, which stay committed.
