#!/usr/bin/env bash
# Live proof that the module's read policy is enough to read a secret, and lets through nothing else.
# The self-test runs it once the complete example is applied, signed in as the identity that applied
# it. It needs terraform, aws and jq.
#
#   read_policy_live.sh <the complete example's directory>
#
# As the role that holds read_policy_json_by_secret of the encrypted secret and nothing else:
#
#   1. it reads the secret, which has a key of your own, so the policy covers the key too;
#   2. it reads the secret's details;
#   3. it is refused another secret, a list of the account's secrets and a new value;
#   4. it is refused the key itself, outside Secrets Manager.
#
# And last, as the identity that applied the example, 5. the secret still holds the version that
# Terraform wrote.
#
# Exit: 0 when all of it holds, 1 when something does not. No value of a secret, account id, identity
# or credential is printed.
set -euo pipefail

example="$(cd "${1:?Give the directory of the complete example.}" && pwd)"

for tool in aws jq terraform; do
  command -v "$tool" >/dev/null || {
    echo "$tool is not installed." >&2
    exit 1
  }
done
export AWS_PAGER=""

failed=0
proved() { printf 'PROVED: %s\n' "$*"; }
wrong() {
  printf 'WRONG:  %s\n' "$*" >&2
  failed=$((failed + 1))
}
finish() {
  if [[ "$failed" -gt 0 ]]; then
    echo "$failed of the checks did not hold." >&2
    exit 1
  fi
  echo "All of it holds."
}

# What AWS refuses, it refuses by the ARN of the role, which has the account id in it.
last_line() { sed -E 's/[0-9]{12}/<account id>/g' <<<"$1" | tail -n 1 | cut -c1-300; }

encrypted="$(terraform -chdir="$example" output -raw encrypted_secret)"
other="$(terraform -chdir="$example" output -raw database_secret)"
role="$(terraform -chdir="$example" output -raw reader_role_name)"
written="$(terraform -chdir="$example" output -json version_ids | jq -r --arg name "$encrypted" '.[$name]')"
secrets="$(terraform -chdir="$example" output -json secrets)"
key_arn="$(jq -r --arg name "$encrypted" '.[$name].kms_key_id' <<<"$secrets")"
AWS_REGION="$(jq -r --arg name "$encrypted" '.[$name].region' <<<"$secrets")"
export AWS_REGION

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

# --- As the identity that applied the example --------------------------------------------------------

printf 'Encrypted for the reader role.\n' >"$work/plaintext"
aws kms encrypt --key-id "$key_arn" --plaintext "fileb://$work/plaintext" --query CiphertextBlob --output text | base64 --decode >"$work/ciphertext" || {
  echo "Could not encrypt with the secret's key, so there is nothing to decrypt." >&2
  exit 1
}

# --- As the reader role ------------------------------------------------------------------------------

caller="$(aws sts get-caller-identity --output json)"
account="$(jq -r .Account <<<"$caller")"
partition="$(jq -r '.Arn | split(":")[1]' <<<"$caller")"

# A new role takes a moment to be known everywhere.
credentials=""
for _ in $(seq 12); do
  if credentials="$(aws sts assume-role --role-arn "arn:${partition}:iam::${account}:role/${role}" \
    --role-session-name read-policy-proof --duration-seconds 900 --query Credentials --output json 2>/dev/null)"; then
    break
  fi
  credentials=""
  sleep 5
done
[[ -n "$credentials" ]] || {
  wrong "Could not assume the role $role."
  finish
}
read -r access_key secret_key session_token < <(jq -r '"\(.AccessKeyId) \(.SecretAccessKey) \(.SessionToken)"' <<<"$credentials")
if [[ -n "${GITHUB_ACTIONS:-}" ]]; then
  printf '::add-mask::%s\n' "$access_key" "$secret_key" "$session_token"
fi

as_reader() {
  env -u AWS_PROFILE AWS_ACCESS_KEY_ID="$access_key" AWS_SECRET_ACCESS_KEY="$secret_key" AWS_SESSION_TOKEN="$session_token" aws "$@"
}

# refused <what is proved> <aws arguments>: AWS refuses the role, and for want of a permission. What
# was let through is not printed, because it can be a value.
refused() {
  local claim="$1" answer
  shift
  if answer="$(as_reader "$@" 2>&1)"; then
    wrong "$claim: it was allowed."
  elif [[ "$answer" == *AccessDenied* ]]; then
    proved "$claim."
  else
    wrong "$claim: it failed for another reason: $(last_line "$answer")"
  fi
}

# The role's policy takes a moment to be known everywhere too, so the first read has two minutes. Only
# the length of the value leaves the command: the example generates 24 characters.
length=""
for _ in $(seq 24); do
  if length="$(as_reader secretsmanager get-secret-value --secret-id "$encrypted" --query 'length(SecretString)' --output text 2>&1)"; then
    break
  fi
  sleep 5
done
if [[ "$length" == 24 ]]; then
  proved "$encrypted: the reader got the value, which is encrypted with a key of your own."
else
  wrong "$encrypted: the reader could not get the value of 24 characters: $(last_line "$length")"
fi

described="$(as_reader secretsmanager describe-secret --secret-id "$encrypted" --query Name --output text 2>&1 || true)"
if [[ "$described" == "$encrypted" ]]; then
  proved "$encrypted: the reader got the secret's details."
else
  wrong "$encrypted: the reader could not get the secret's details: $(last_line "$described")"
fi

refused "$other: the reader is refused another secret" secretsmanager get-secret-value --secret-id "$other"
refused "$encrypted: the reader is refused a list of the account's secrets" secretsmanager list-secrets --max-items 1
refused "$encrypted: the reader is refused a new value" secretsmanager put-secret-value --secret-id "$encrypted" --secret-string "Written by the reader role."
refused "$encrypted: the reader is refused the secret's key outside Secrets Manager" kms decrypt --key-id "$key_arn" --ciphertext-blob "fileb://$work/ciphertext"

# --- As the identity that applied the example --------------------------------------------------------

current="$(aws secretsmanager get-secret-value --secret-id "$encrypted" --query VersionId --output text 2>&1 || true)"
if [[ -n "$written" && "$current" == "$written" ]]; then
  proved "$encrypted: the secret holds the version that Terraform wrote."
else
  wrong "$encrypted: the secret does not hold the version that Terraform wrote."
fi

finish
