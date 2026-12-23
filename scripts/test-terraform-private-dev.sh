#!/usr/bin/env bash
set +x
set -euo pipefail
umask 077
fail() { printf 'Private Terraform fixture failed at %s.\n' "$1" >&2; exit 1; }
workspace=$(mktemp -d "${RUNNER_TEMP:-/tmp}/gis-tf-privacy-fixture.XXXXXXXX" 2>/dev/null) || fail mktemp
trap 'rm -rf -- "$workspace" >/dev/null 2>&1' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
script="$PWD/scripts/terraform-private-dev.sh"
[[ -f "$script" ]] || fail source
export CHECKPOINT_DISABLE=1
unset AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY AWS_SESSION_TOKEN AWS_PROFILE AWS_ROLE_ARN AWS_WEB_IDENTITY_TOKEN_FILE
readonly old=fictional-prior@fixture.invalid new=fictional-new@fixture.invalid
output_before=$(wc -c < "${GITHUB_OUTPUT:-/dev/null}") || fail output
cd "$workspace" || fail directory
e=infra/environments/dev
mkdir -p "$e" private-runner
cat > "$e/main.tf" <<'HCL'
terraform {
  required_version = "= 1.14.3"
}
variable "budget_alert_email" {
  type = string
}
resource "terraform_data" "fixture" {
  for_each = toset(["fictional-key@fixture.invalid"])
  input = var.budget_alert_email
}
HCL
export TF_VAR_budget_alert_email="$old"
terraform "-chdir=$e" init -input=false > fixture.init 2>&1 || fail init
terraform "-chdir=$e" apply -input=false -auto-approve > fixture.seed 2>&1 || fail seed
export TF_VAR_budget_alert_email="$new"
terraform "-chdir=$e" plan -input=false -out="$workspace/reference.tfplan" > fixture.plan 2>&1 || fail reference-plan
terraform "-chdir=$e" show -json "$workspace/reference.tfplan" > fixture.json 2> fixture.stderr || fail reference-show
jq -e --arg old "$old" --arg new "$new" '
  (.resource_changes | length) == 1 and .resource_changes[0].change.before.input == $old
   and .resource_changes[0].change.after.input == $new and .resource_changes[0].change.actions == ["update"]
' fixture.json >/dev/null 2>&1 || fail reference-assertion
# Only the no-plan-argument state read is synthesized. All init/plan/apply
# operations and the prior-value check use the real, pinned Terraform engine.
REAL_TERRAFORM=$(command -v terraform) || fail locate-terraform
export REAL_TERRAFORM
export FIXTURE_METADATA="$workspace/fake-dev-terraform-state.json"
cat > "$FIXTURE_METADATA" <<'FIXTURE_STATE'
{"format_version":"1.0","values":{"root_module":{"child_modules":[{"address":"module.application","child_modules":[{"address":"module.application.module.observability","resources":[{"address":"module.application.module.observability.aws_sns_topic.alarms","type":"aws_sns_topic","values":{"arn":"arn:aws:sns:us-east-1:000000000000:gis-dev-alarms","name":"gis-dev-alarms"}},{"address":"module.application.module.observability.aws_sns_topic_subscription.email","type":"aws_sns_topic_subscription","values":{"endpoint":"fictional-new@fixture.invalid","topic_arn":"arn:aws:sns:us-east-1:000000000000:gis-dev-alarms","protocol":"email","pending_confirmation":false,"id":"arn:aws:sns:us-east-1:000000000000:gis-dev-alarms:example"}},{"address":"module.application.module.observability.aws_budgets_budget.monthly","type":"aws_budgets_budget","values":{"name":"gis-dev-monthly","notification":[{"notification_type":"FORECASTED","comparison_operator":"GREATER_THAN","threshold":80,"threshold_type":"PERCENTAGE","subscriber_email_addresses":["fictional-new@fixture.invalid"]}]}}]}]}]}}}
FIXTURE_STATE
mkdir "$workspace/bin" || fail setup
cat > "$workspace/bin/terraform" <<'TERRAFORM_SHIM'
#!/usr/bin/env bash
set -eu
if [[ $# == 3 && "$2" == show && "$3" == -json ]]; then
  [[ -z "${TF_VAR_budget_alert_email+x}" ]] || exit 22
  cat "$FIXTURE_METADATA"
else
  exec "$REAL_TERRAFORM" "$@"
fi
TERRAFORM_SHIM
chmod 700 "$workspace/bin/terraform" || fail setup
for mode in preview deploy; do
  : > "$workspace/summary"
  PATH="$workspace/bin:$PATH" RUNNER_TEMP="$workspace/private-runner" GITHUB_STEP_SUMMARY="$workspace/summary" \
    bash "$script" "$mode" fixture-bucket us-east-1 fixture-kms dev > "$mode.out" 2> "$mode.err" || fail "$mode-run"
  grep -q "Terraform $mode succeeded." "$mode.out" || fail "$mode-exit"
  tail -n +3 "$workspace/summary" | jq -e '.update == 1 and .delete == 0 and .replace == 0 and .alert_writes == 0' >/dev/null 2>&1 || fail "$mode-summary"
  if grep -Eq 'fixture\.invalid|fixture-bucket|fixture-kms' "$mode.out" "$mode.err" "$workspace/summary"; then fail "$mode-redaction"; fi
  [[ -z "$(find "$workspace/private-runner" -mindepth 1 -print)" ]] || fail "$mode-cleanup"
  printf 'PASS private Terraform %s: counts only and scratch removed.\n' "$mode"
done
output_after=$(wc -c < "${GITHUB_OUTPUT:-/dev/null}") || fail output
[[ "$output_before" == "$output_after" ]] || fail unexpected-output
terraform "-chdir=$e" show -json 2> fixture.final.err | jq -e --arg n "$new" '.values.root_module.resources[0].values.input == $n' >/dev/null 2>&1 || fail final-state
printf 'PASS prior fixture value was present in state; no workflow outputs were written.\n'
