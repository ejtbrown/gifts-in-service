#!/usr/bin/env bash
set +x
set -euo pipefail
umask 077
fail() { printf 'Terraform %s failed; private details were not published.\n' "$1" >&2; exit 1; }
[[ $# == 5 ]] || fail arguments
mode=$1 bucket=$2 region=$3 kms=$4 env=$5
case "$mode:$env" in preview:dev|deploy:dev) ;; *) fail arguments;; esac
[[ -n "$bucket" && -n "$region" && -n "$kms" && -n "${TF_VAR_budget_alert_email:-}" ]] || fail configuration
# Do not let runner defaults switch on Terraform tracing or inject arguments.
while IFS= read -r name; do unset "$name"; done < <(compgen -A variable TF_CLI_ARGS || :)
unset TF_LOG TF_LOG_CORE TF_LOG_PROVIDER TF_LOG_PATH TF_LOG_SDK TF_LOG_SDK_PROTO
work=$(mktemp -d "${RUNNER_TEMP:-/tmp}/gis-tf.XXXXXXXX" 2>/dev/null) || fail workspace
trap 'rm -rf -- "$work" >/dev/null 2>&1' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
export TF_IN_AUTOMATION=true
tf() { terraform "-chdir=infra/environments/$env" "$@"; }
tf init -input=false "-backend-config=bucket=$bucket" \
  "-backend-config=key=$env/terraform.tfstate" "-backend-config=region=$region" \
  "-backend-config=kms_key_id=$kms" >"$work/init" 2>&1 || fail init
flags=()
if [[ "$mode" == preview ]]; then flags=(-refresh=false -lock=false); fi
tf plan ${flags[@]+"${flags[@]}"} -input=false "-out=$work/plan" >"$work/plan.log" 2>&1 || fail plan
tf show -json "$work/plan" >"$work/plan.json" 2>"$work/show" || fail show
jq -se '
  if length != 1 then error("invalid plan count") else .[0] end
  | if type != "object" or .errored != false or (.format_version | type) != "string"
       or (.format_version | test("^1[.]") | not)
       or ((has("resource_changes") and (.resource_changes | type) != "array"))
    then error("invalid plan schema") else . end
  | reduce (.resource_changes // [] | .[]) as $r
    ({create:0, update:0, delete:0, replace:0, read:0, unchanged:0, forget:0, alert_writes:0};
      ($r.change.actions) as $a
      | if ($r.type == "aws_sns_topic_subscription" or $r.type == "aws_budgets_budget") and $a != ["no-op"] and $a != ["read"] then .alert_writes += 1 else . end
      |
      if $a == ["create"] then .create += 1
      elif $a == ["update"] then .update += 1
      elif $a == ["delete"] then .delete += 1
      elif $a == ["delete","create"] or $a == ["create","delete"] then .replace += 1
      elif $a == ["read"] then .read += 1
      elif $a == ["no-op"] then .unchanged += 1
      elif $a == ["forget"] or $a == ["create","forget"] then .forget += 1
      else error("invalid action") end)
' "$work/plan.json" >"$work/counts" 2>"$work/jq" || fail summary
if [[ "$mode" == deploy ]]; then
  # Changing or removing alert targets is not part of the app rollout.
  jq -e '.delete == 0 and .replace == 0 and .forget == 0 and .alert_writes == 0' "$work/counts" >/dev/null 2>&1 || fail destructive-plan
fi
{
  printf '### Terraform dev plan (change counts only)\n\n'
  cat "$work/counts"
} 2>"$work/summary" >> "${GITHUB_STEP_SUMMARY:?}" || fail summary
if [[ "$mode" == deploy ]]; then
  tf apply -input=false "$work/plan" >"$work/apply" 2>&1 || fail apply
fi
printf 'Terraform %s succeeded.\n' "$mode"
