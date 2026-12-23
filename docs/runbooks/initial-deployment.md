# Initial deployment

## 1. Bootstrap once

Use a separately authorized AWS operator, Terraform 1.14.x, and the intended region:

```bash
terraform -chdir=infra/bootstrap init
terraform -chdir=infra/bootstrap apply \
  -var='github_repository=OWNER/REPOSITORY' \
  -var='github_repository_ids={"owner_id":"OWNER_ID","repository_id":"REPOSITORY_ID"}'
terraform -chdir=infra/bootstrap output
```

Obtain immutable IDs with
`gh api repos/OWNER/REPOSITORY --jq '{owner_id:.owner.id,repository_id:.id}'`.
Repositories created after July 15, 2026 require these IDs in their GitHub OIDC
trust subject. Omit `github_repository_ids` only when CloudTrail confirms the
repository still emits the legacy name-only subject.

Record the state bucket, state KMS ARN, exact dev/prod deploy role ARNs, and read-only dev plan role ARN in protected GitHub Environment variables. The OIDC trust is restricted to the exact repository and `dev`, `prod`, or `dev-plan` environment; no long-lived AWS keys are used.

## 2. Configure protected environments

Allow only the protected `dev` branch to use the `dev` environment. The Dev environment deploys without review after all CI checks. No production deployment is configured yet; if a `prod` environment exists, preserve its protection and leave it unused until production is explicitly provisioned. Preserve the legacy protected `dev-plan` environment and read-only role; they are not used by new CI runs because PRs must not access live state.

Set `AWS_DEPLOY_ROLE_ARN`, `AWS_REGION`, `TF_STATE_BUCKET`, `TF_STATE_KMS_KEY_ARN`, `CHURCH_DISPLAY_NAME`, `PRIVACY_CONTACT_EMAIL`, `HELP_CONTACT_EMAIL`, `SES_SENDER_EMAIL`, and `SES_SENDER_DOMAIN` in the `dev` environment. The guarded Dev deployment resolves the existing budget alert recipient privately from Dev state. `CUSTOM_DOMAIN_NAME` and its managed `ROUTE53_ZONE_ID` are optional in development and will be required in a future production rollout.

For a domain identity already managed outside this stack, set `SES_USE_DOMAIN_IDENTITY=true` and `SES_MANAGE_SENDER_IDENTITY=false`. The application then authorizes the exact `SES_SENDER_EMAIL` under that domain without importing, replacing, or changing the existing SES identity. Leave `SES_MANAGE_SENDER_IDENTITY=true` when this stack should create and own the identity.

After legal/operational review, set `BEDROCK_ZERO_RETENTION_CONFIRMED`, `BEDROCK_INVOCATION_LOGGING_REVIEWED`, `BODY_LOGGING_DISABLED_CONFIRMED`, `SES_PRODUCTION_READY`, and `POLICY_COPY_REVIEWED` to the exact string `true`. These are attestations, not inferred defaults. Complete [the checklist](../preflight-checklist.md).

## 3. Validate and deploy

Run CI locally or wait for a green protected commit:

```bash
cp .env.example .env
pnpm install --frozen-lockfile
pnpm typecheck && pnpm test && pnpm eval:ai
pnpm build && pnpm build:lambdas
pnpm infra:validate
```

Merge changes through `dev` while holding the project Session Lock. The CI workflow validates the commit, generates a CycloneDX production-dependency SBOM and SHA-256 inventory (including `/deployment.json`), and packages those records with its frontend and Lambda artifacts. Deployment verifies the inventory and revision/tree marker, assumes the Dev OIDC role, runs Dev preflight, applies the guarded saved plan with the encrypted native-lockfile backend, invokes the migration Lambda, syncs the web build to private S3 with KMS encryption, waits for CloudFront invalidation, and verifies the live revision/tree marker and non-destructive canonical/legacy-host smoke checks.

After deployed acceptance passes, promote `dev` to `main` with a merge-commit pull request. Verify the promoted tree is identical to the validated Dev tree, and wait for the exact `main` revision's application, Terraform and CodeQL checks. The main deployment job is intentionally skipped; production will be configured in a later rollout. See [repository governance](../repository-governance.md).

The deployment preflight reads `infra/database-release.json`, requires at least one year of remaining standard support, and verifies through the regional RDS API that the selected Aurora PostgreSQL engine reports `available`. Aurora 17.7 is deliberately pinned as an LTS release; automatic minor upgrades are disabled so AWS does not move the cluster away from that LTS line without a reviewed configuration change.

For a controlled command-line deployment, use the backend command emitted by bootstrap, apply the environment root, invoke `gis-ENV-migration`, then upload `apps/web/dist` to the Terraform `frontend_bucket` output and invalidate `distribution_id`.

## 4. Bootstrap staff and smoke test

Create the first Cognito user with a reviewed church address outside source control, add it to `gis-admin`, require TOTP enrollment, and verify that password replacement and TOTP setup complete on `/staff` without a hosted Cognito redirect. Never use the local fake staff endpoint in AWS. Follow [staff access](staff-access.md).

With clearly fictional data, verify magic-link delivery, fragment removal, new profile approval, staff search with supported evidence, pause/search exclusion, reactivation, member deletion, SES feedback, queue depth, alarms, and dashboard. Confirm the direct API endpoint rejects requests without the CloudFront origin header.

Do not enable production traffic if migration output, smoke tests, retention/logging review, SES feedback, or TOTP setup is incomplete.
