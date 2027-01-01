# Tests for the module. aws is mocked (no credentials, no cloud); the random provider runs for real
# to open the ephemeral generator. command = apply is used where a value is written, so that the
# ephemeral resource and the write-only argument are exercised:
#   terraform init -backend=false && terraform test

# The provider checks that a policy is put on a well formed ARN, so the mock hands one out.
mock_provider "aws" {
  mock_data "aws_partition" {
    defaults = {
      partition = "aws"
    }
  }

  mock_data "aws_region" {
    defaults = {
      region = "eu-west-2"
    }
  }

  mock_data "aws_caller_identity" {
    defaults = {
      account_id = "111122223333"
    }
  }

  mock_resource "aws_secretsmanager_secret" {
    defaults = {
      arn = "arn:aws:secretsmanager:eu-west-2:111122223333:secret:mock-AbCdEf"
    }
  }
}

# What the module builds from the required inputs: one supplied and one generated secret.
run "supplied_and_generated" {
  command = apply

  variables {
    tags = { Environment = "tst" }
    secrets = {
      "ldo/tst/supplied"  = {}
      "ldo/tst/generated" = { generate = true }
    }
    secret_values = { "ldo/tst/supplied" = "s3cr3t-value" }
  }

  assert {
    condition     = length(aws_secretsmanager_secret.this) == 2 && length(aws_secretsmanager_secret_version.this) == 2
    error_message = "Each secret should get a secret and a version."
  }

  assert {
    condition     = aws_secretsmanager_secret.this["ldo/tst/supplied"].name == "ldo/tst/supplied"
    error_message = "The secret's name should be the map key."
  }

  assert {
    condition     = alltrue([for s in aws_secretsmanager_secret.this : s.recovery_window_in_days == 30])
    error_message = "recovery_window_in_days should default to 30."
  }

  assert {
    condition     = alltrue([for s in aws_secretsmanager_secret.this : s.kms_key_id == null && s.force_overwrite_replica_secret == false && length(s.replica) == 0])
    error_message = "With nothing else set a secret has no key of its own and no replicas."
  }

  assert {
    condition     = alltrue([for v in aws_secretsmanager_secret_version.this : v.secret_string_wo_version == 1])
    error_message = "secret_string_wo_version should default to 1 for a write-only value."
  }

  assert {
    condition     = alltrue([for v in aws_secretsmanager_secret_version.this : nonsensitive(v.secret_string == null) && nonsensitive(v.secret_binary == null)])
    error_message = "A write-only value should leave secret_string and secret_binary unset, so nothing is kept in state."
  }

  assert {
    condition     = length(aws_secretsmanager_secret_policy.this) == 0 && length(aws_secretsmanager_secret_rotation.this) == 0
    error_message = "A secret with no policy or rotation input should get neither."
  }

  assert {
    condition     = output.secrets["ldo/tst/supplied"].value_in_state == false && output.secrets["ldo/tst/supplied"].has_policy == false
    error_message = "The secrets output should say the value is not in state and there is no policy."
  }
}

run "tags_are_merged" {
  command = apply

  variables {
    tags = { Environment = "tst", Owner = "platform" }
    secrets = {
      "ldo/tst/db" = {
        generate = true
        tags     = { Component = "database", Owner = "data" }
      }
    }
  }

  assert {
    condition     = aws_secretsmanager_secret.this["ldo/tst/db"].tags == tomap({ Environment = "tst", Owner = "data", Component = "database" })
    error_message = "A secret's own tags should be merged over the module's tags."
  }

  assert {
    condition     = output.tags["ldo/tst/db"]["Component"] == "database"
    error_message = "The tags output should carry the merged tags."
  }
}

run "settings_pass_through" {
  command = apply

  variables {
    region = "eu-west-1"
    secrets = {
      "ldo/tst/partner" = {
        description                    = "A key held by a partner."
        kms_key_id                     = "arn:aws:kms:eu-west-1:111122223333:key/1234abcd-12ab-34cd-56ef-1234567890ab"
        type                           = "SalesforceClientSecret"
        recovery_window_in_days        = 7
        force_overwrite_replica_secret = true
        generate                       = true
        secret_string_wo_version       = 3
        version_stages                 = ["AWSCURRENT", "blue"]
      }
    }
  }

  expect_failures = [check.recovery_window_30_days]

  assert {
    condition     = aws_secretsmanager_secret.this["ldo/tst/partner"].description == "A key held by a partner."
    error_message = "description should pass through."
  }

  assert {
    condition     = aws_secretsmanager_secret.this["ldo/tst/partner"].kms_key_id == "arn:aws:kms:eu-west-1:111122223333:key/1234abcd-12ab-34cd-56ef-1234567890ab"
    error_message = "kms_key_id should pass through."
  }

  assert {
    condition     = aws_secretsmanager_secret.this["ldo/tst/partner"].type == "SalesforceClientSecret"
    error_message = "type should pass through."
  }

  assert {
    condition     = aws_secretsmanager_secret.this["ldo/tst/partner"].recovery_window_in_days == 7 && aws_secretsmanager_secret.this["ldo/tst/partner"].force_overwrite_replica_secret == true
    error_message = "recovery_window_in_days and force_overwrite_replica_secret should pass through."
  }

  assert {
    condition     = aws_secretsmanager_secret_version.this["ldo/tst/partner"].secret_string_wo_version == 3
    error_message = "secret_string_wo_version should pass through, so that raising it writes the value again."
  }

  assert {
    condition     = aws_secretsmanager_secret_version.this["ldo/tst/partner"].version_stages == toset(["AWSCURRENT", "blue"])
    error_message = "version_stages should pass through."
  }

  assert {
    condition     = aws_secretsmanager_secret.this["ldo/tst/partner"].region == "eu-west-1" && aws_secretsmanager_secret_version.this["ldo/tst/partner"].region == "eu-west-1"
    error_message = "region should reach the secret and its version."
  }
}

run "value_kept_in_state" {
  command = apply

  variables {
    secrets                = { "ldo/tst/shared-key" = {} }
    secret_values_in_state = { "ldo/tst/shared-key" = "in-state-value" }
  }

  expect_failures = [check.values_kept_out_of_state]

  assert {
    condition     = nonsensitive(aws_secretsmanager_secret_version.this["ldo/tst/shared-key"].secret_string) == "in-state-value"
    error_message = "A value from secret_values_in_state should be written through secret_string."
  }

  assert {
    condition     = aws_secretsmanager_secret_version.this["ldo/tst/shared-key"].secret_string_wo_version == null
    error_message = "A value kept in state takes no secret_string_wo_version."
  }

  assert {
    condition     = output.secrets["ldo/tst/shared-key"].value_in_state == true
    error_message = "The secrets output should say the value is in state."
  }
}

run "binary_kept_in_state" {
  command = apply

  variables {
    secrets                  = { "ldo/tst/keystore" = {} }
    secret_binaries_in_state = { "ldo/tst/keystore" = "aGVsbG8gd29ybGQ=" }
  }

  expect_failures = [check.values_kept_out_of_state]

  assert {
    condition     = nonsensitive(aws_secretsmanager_secret_version.this["ldo/tst/keystore"].secret_binary) == "aGVsbG8gd29ybGQ="
    error_message = "A value from secret_binaries_in_state should be written through secret_binary."
  }

  assert {
    condition     = nonsensitive(aws_secretsmanager_secret_version.this["ldo/tst/keystore"].secret_string == null) && aws_secretsmanager_secret_version.this["ldo/tst/keystore"].secret_string_wo_version == null
    error_message = "A binary value takes neither secret_string nor secret_string_wo_version."
  }
}

run "no_value_from_terraform" {
  command = apply

  variables {
    secrets = { "ldo/tst/filled-elsewhere" = { write_value = false } }
  }

  assert {
    condition     = length(aws_secretsmanager_secret.this) == 1 && length(aws_secretsmanager_secret_version.this) == 0
    error_message = "write_value = false should create the secret and no version."
  }

  assert {
    condition     = output.secrets["ldo/tst/filled-elsewhere"].version_id == null && length(output.version_ids) == 0
    error_message = "A secret Terraform gives no value has no version id."
  }
}

run "replicas" {
  command = apply

  variables {
    secrets = {
      "ldo/tst/replicated" = {
        generate = true
        replicas = {
          "eu-west-1" = {}
          "us-east-1" = { kms_key_id = "alias/replica-key" }
        }
      }
    }
  }

  assert {
    condition     = length(aws_secretsmanager_secret.this["ldo/tst/replicated"].replica) == 2
    error_message = "Each entry of replicas should become a replica block."
  }

  assert {
    condition     = one([for r in aws_secretsmanager_secret.this["ldo/tst/replicated"].replica : r.kms_key_id if r.region == "us-east-1"]) == "alias/replica-key"
    error_message = "A replica's kms_key_id should pass through with its Region."
  }

  assert {
    condition     = output.replica_regions["ldo/tst/replicated"] == tolist(["eu-west-1", "us-east-1"])
    error_message = "The replica_regions output should list the Regions."
  }
}

run "policy_from_statements" {
  command = apply

  variables {
    secrets = {
      "ldo/tst/shared" = {
        generate = true
        policy_statements = [
          {
            sid     = "ReadFromTheOtherAccount"
            actions = ["secretsmanager:GetSecretValue", "secretsmanager:DescribeSecret"]
            principals = [
              { type = "AWS", identifiers = ["arn:aws:iam::111122223333:role/app"] },
              { type = "AWS", identifiers = ["arn:aws:iam::444455556666:role/app"] },
              { type = "Service", identifiers = ["ecs-tasks.amazonaws.com"] },
            ]
            conditions = [
              { test = "StringEquals", variable = "aws:PrincipalOrgID", values = ["o-example"] },
              { test = "StringEquals", variable = "aws:SourceAccount", values = ["111122223333"] },
              { test = "Bool", variable = "aws:SecureTransport", values = ["true"] },
            ]
          },
          {
            effect     = "Deny"
            actions    = ["secretsmanager:DeleteSecret"]
            principals = [{ type = "*", identifiers = ["*"] }]
          },
        ]
      }
    }
  }

  assert {
    condition     = length(aws_secretsmanager_secret_policy.this) == 1 && aws_secretsmanager_secret_policy.this["ldo/tst/shared"].block_public_policy == true
    error_message = "A secret with policy_statements should get a policy, with block_public_policy on by default."
  }

  assert {
    condition     = aws_secretsmanager_secret_policy.this["ldo/tst/shared"].secret_arn == aws_secretsmanager_secret.this["ldo/tst/shared"].arn
    error_message = "The policy should be put on the secret."
  }

  assert {
    condition     = jsondecode(aws_secretsmanager_secret_policy.this["ldo/tst/shared"].policy).Version == "2012-10-17" && length(jsondecode(aws_secretsmanager_secret_policy.this["ldo/tst/shared"].policy).Statement) == 2
    error_message = "The policy should hold the two statements and nothing else."
  }

  assert {
    condition     = jsondecode(aws_secretsmanager_secret_policy.this["ldo/tst/shared"].policy).Statement[0].Principal.AWS == ["arn:aws:iam::111122223333:role/app", "arn:aws:iam::444455556666:role/app"]
    error_message = "Principals of one type should be grouped under that type."
  }

  assert {
    condition     = jsondecode(aws_secretsmanager_secret_policy.this["ldo/tst/shared"].policy).Statement[0].Principal.Service == ["ecs-tasks.amazonaws.com"]
    error_message = "A second principal type should get its own key."
  }

  assert {
    condition     = jsondecode(aws_secretsmanager_secret_policy.this["ldo/tst/shared"].policy).Statement[0].Resource == ["*"] && jsondecode(aws_secretsmanager_secret_policy.this["ldo/tst/shared"].policy).Statement[0].Effect == "Allow"
    error_message = "A statement should default to Allow on this secret."
  }

  assert {
    condition     = jsondecode(aws_secretsmanager_secret_policy.this["ldo/tst/shared"].policy).Statement[0].Condition.StringEquals["aws:PrincipalOrgID"] == ["o-example"] && jsondecode(aws_secretsmanager_secret_policy.this["ldo/tst/shared"].policy).Statement[0].Condition.StringEquals["aws:SourceAccount"] == ["111122223333"] && jsondecode(aws_secretsmanager_secret_policy.this["ldo/tst/shared"].policy).Statement[0].Condition.Bool["aws:SecureTransport"] == ["true"]
    error_message = "Conditions should be grouped by test, then by variable."
  }

  assert {
    condition     = jsondecode(aws_secretsmanager_secret_policy.this["ldo/tst/shared"].policy).Statement[1].Effect == "Deny" && !can(jsondecode(aws_secretsmanager_secret_policy.this["ldo/tst/shared"].policy).Statement[1].Sid) && !can(jsondecode(aws_secretsmanager_secret_policy.this["ldo/tst/shared"].policy).Statement[1].Condition)
    error_message = "A statement with no sid and no conditions should carry neither key."
  }

  assert {
    condition     = jsondecode(aws_secretsmanager_secret_policy.this["ldo/tst/shared"].policy).Statement[1].Principal == "*"
    error_message = "A principal of type * should be written as the string \"*\": AWS refuses a map with a key of *."
  }

  assert {
    condition     = output.secrets["ldo/tst/shared"].has_policy == true
    error_message = "The secrets output should say the secret has a policy."
  }
}

run "policy_as_json" {
  command = apply

  variables {
    secrets = {
      "ldo/tst/json-policy" = {
        generate            = true
        block_public_policy = false
        policy              = "{\"Version\":\"2012-10-17\",\"Statement\":[{\"Effect\":\"Allow\",\"Principal\":{\"AWS\":\"arn:aws:iam::111122223333:root\"},\"Action\":\"secretsmanager:GetSecretValue\",\"Resource\":\"*\"}]}"
      }
    }
  }

  expect_failures = [check.public_policy_blocked]

  assert {
    condition     = jsondecode(aws_secretsmanager_secret_policy.this["ldo/tst/json-policy"].policy).Statement[0].Principal.AWS == "arn:aws:iam::111122223333:root"
    error_message = "policy should be written as given."
  }

  assert {
    condition     = aws_secretsmanager_secret_policy.this["ldo/tst/json-policy"].block_public_policy == false
    error_message = "block_public_policy = false should pass through."
  }
}

run "rotation_by_days" {
  command = apply

  variables {
    secrets = {
      "ldo/tst/rotated" = {
        generate = true
        rotation = {
          rotation_lambda_arn      = "arn:aws:lambda:eu-west-2:111122223333:function:rotate"
          automatically_after_days = 30
        }
      }
    }
  }

  assert {
    condition     = aws_secretsmanager_secret_rotation.this["ldo/tst/rotated"].rotation_lambda_arn == "arn:aws:lambda:eu-west-2:111122223333:function:rotate"
    error_message = "rotation_lambda_arn should pass through."
  }

  assert {
    condition     = aws_secretsmanager_secret_rotation.this["ldo/tst/rotated"].rotation_rules[0].automatically_after_days == 30
    error_message = "automatically_after_days should become the rotation rule."
  }

  assert {
    condition     = aws_secretsmanager_secret_rotation.this["ldo/tst/rotated"].rotate_immediately == true
    error_message = "rotate_immediately should default to true, as in the provider."
  }

  assert {
    condition     = aws_secretsmanager_secret_rotation.this["ldo/tst/rotated"].secret_id == aws_secretsmanager_secret.this["ldo/tst/rotated"].id
    error_message = "The rotation should be set on the secret."
  }

  assert {
    condition     = output.secrets["ldo/tst/rotated"].has_rotation == true && contains(keys(output.rotation_enabled), "ldo/tst/rotated")
    error_message = "The outputs should say the secret has a rotation."
  }
}

run "rotation_by_schedule" {
  command = apply

  variables {
    secrets = {
      "ldo/tst/scheduled" = {
        generate = true
        rotation = {
          rotation_lambda_arn = "arn:aws:lambda:eu-west-2:111122223333:function:rotate"
          rotate_immediately  = false
          schedule_expression = "cron(0 3 ? * SUN *)"
          duration            = "3h"
        }
      }
    }
  }

  assert {
    condition     = aws_secretsmanager_secret_rotation.this["ldo/tst/scheduled"].rotation_rules[0].schedule_expression == "cron(0 3 ? * SUN *)" && aws_secretsmanager_secret_rotation.this["ldo/tst/scheduled"].rotation_rules[0].duration == "3h"
    error_message = "schedule_expression and duration should become the rotation rule."
  }

  assert {
    condition     = aws_secretsmanager_secret_rotation.this["ldo/tst/scheduled"].rotate_immediately == false
    error_message = "rotate_immediately = false should pass through."
  }
}

run "rotation_switched_off" {
  command = apply

  variables {
    secrets = {
      "ldo/tst/managed-by-aws" = {
        write_value = false
        rotation    = { rotation_enabled = false }
      }
    }
  }

  assert {
    condition     = aws_secretsmanager_secret_rotation.this["ldo/tst/managed-by-aws"].rotation_enabled == false && length(aws_secretsmanager_secret_rotation.this["ldo/tst/managed-by-aws"].rotation_rules) == 0
    error_message = "rotation_enabled = false should be sent with no rotation rules."
  }
}

run "external_rotation" {
  command = apply

  variables {
    secrets = {
      "ldo/tst/external" = {
        type        = "SalesforceClientSecret"
        write_value = false
        rotation = {
          automatically_after_days          = 60
          external_secret_rotation_role_arn = "arn:aws:iam::111122223333:role/rotate-external"
          external_secret_rotation_metadata = { consumerKey = "abc", appId = "123" }
        }
      }
    }
  }

  assert {
    condition     = aws_secretsmanager_secret_rotation.this["ldo/tst/external"].external_secret_rotation_role_arn == "arn:aws:iam::111122223333:role/rotate-external"
    error_message = "external_secret_rotation_role_arn should pass through."
  }

  assert {
    condition     = { for m in aws_secretsmanager_secret_rotation.this["ldo/tst/external"].external_secret_rotation_metadata : m.key => m.value } == { appId = "123", consumerKey = "abc" }
    error_message = "Each entry of external_secret_rotation_metadata should become a key and value block."
  }
}

run "outputs" {
  command = apply

  variables {
    secrets = {
      "ldo/tst/a" = { generate = true }
      "ldo/tst/b" = { write_value = false }
    }
  }

  assert {
    condition     = output.arns["ldo/tst/a"] == aws_secretsmanager_secret.this["ldo/tst/a"].arn && length(output.arns) == 2
    error_message = "arns should map every secret name to its ARN."
  }

  assert {
    condition     = keys(output.version_ids) == ["ldo/tst/a"] && output.version_ids["ldo/tst/a"] == aws_secretsmanager_secret_version.this["ldo/tst/a"].version_id
    error_message = "version_ids should hold the secrets Terraform gives a value."
  }

  assert {
    condition     = output.secrets["ldo/tst/a"].secret_string_wo_version == 1 && output.secrets["ldo/tst/b"].secret_string_wo_version == null
    error_message = "The secrets output should carry the write-only version, and null without one."
  }

  assert {
    condition     = length(output.kms_key_ids) == 2 && length(output.regions) == 2 && length(output.rotation_enabled) == 0
    error_message = "kms_key_ids and regions should cover every secret, and rotation_enabled only the rotated ones."
  }
}

run "warns_without_secrets" {
  command = plan

  expect_failures = [check.has_secrets]

  assert {
    condition     = output.read_policy_json == null && length(output.read_policy_json_by_secret) == 0
    error_message = "With no secrets there is no policy to write."
  }
}

run "warns_on_no_recovery_window" {
  command = plan

  variables {
    secrets = { "ldo/tst/throwaway" = { generate = true, recovery_window_in_days = 0 } }
  }

  expect_failures = [check.recovery_window_30_days]
}

run "warns_on_a_short_generated_value" {
  command = plan

  variables {
    secrets = { "ldo/tst/short" = { generate = true, length = 8 } }
  }

  expect_failures = [check.generated_secrets_have_length]
}

run "refuses_a_name_aws_does_not_take" {
  command = plan

  variables {
    secrets = { "ldo/tst/has space" = { generate = true } }
  }

  expect_failures = [var.secrets]
}

run "refuses_a_recovery_window_between_1_and_6" {
  command = plan

  variables {
    secrets = { "ldo/tst/a" = { generate = true, recovery_window_in_days = 5 } }
  }

  expect_failures = [var.secrets]
}

run "refuses_a_secret_with_no_value" {
  command = plan

  variables {
    secrets = { "ldo/tst/a" = {} }
  }

  expect_failures = [var.secrets]
}

run "refuses_a_value_from_two_places" {
  command = plan

  variables {
    secrets                = { "ldo/tst/a" = {} }
    secret_values          = { "ldo/tst/a" = "one" }
    secret_values_in_state = { "ldo/tst/a" = "two" }
  }

  # The check on values in state reports as well, since the value is given that way.
  expect_failures = [var.secrets, check.values_kept_out_of_state]
}

run "refuses_a_generated_secret_with_a_value" {
  command = plan

  variables {
    secrets       = { "ldo/tst/a" = { generate = true } }
    secret_values = { "ldo/tst/a" = "one" }
  }

  expect_failures = [var.secrets]
}

run "refuses_a_value_for_a_secret_that_is_not_there" {
  command = plan

  variables {
    secrets       = { "ldo/tst/a" = { generate = true } }
    secret_values = { "ldo/tst/typo" = "one" }
  }

  expect_failures = [var.secrets]
}

run "refuses_a_value_when_write_value_is_off" {
  command = plan

  variables {
    secrets       = { "ldo/tst/a" = { write_value = false } }
    secret_values = { "ldo/tst/a" = "one" }
  }

  expect_failures = [var.secrets]
}

run "refuses_a_write_only_version_on_a_value_in_state" {
  command = plan

  variables {
    secrets                = { "ldo/tst/a" = { secret_string_wo_version = 2 } }
    secret_values_in_state = { "ldo/tst/a" = "one" }
  }

  # The check on values in state reports as well, since the value is given that way.
  expect_failures = [var.secrets, check.values_kept_out_of_state]
}

run "refuses_a_write_only_version_that_is_not_a_whole_number" {
  command = plan

  variables {
    secrets = { "ldo/tst/a" = { generate = true, secret_string_wo_version = 1.5 } }
  }

  expect_failures = [var.secrets]
}

run "refuses_generation_minimums_over_the_length" {
  command = plan

  variables {
    secrets = { "ldo/tst/a" = { generate = true, length = 8, min_lower = 4, min_upper = 4, min_numeric = 4 } }
  }

  expect_failures = [var.secrets]
}

run "refuses_policy_and_policy_statements_together" {
  command = plan

  variables {
    secrets = {
      "ldo/tst/a" = {
        generate = true
        policy   = "{}"
        policy_statements = [{
          actions    = ["secretsmanager:GetSecretValue"]
          principals = [{ type = "AWS", identifiers = ["arn:aws:iam::111122223333:root"] }]
        }]
      }
    }
  }

  expect_failures = [var.secrets]
}

run "refuses_a_policy_that_is_not_json" {
  command = plan

  variables {
    secrets = { "ldo/tst/a" = { generate = true, policy = "not json" } }
  }

  expect_failures = [var.secrets]
}

run "refuses_a_statement_without_a_principal" {
  command = plan

  variables {
    secrets = {
      "ldo/tst/a" = {
        generate          = true
        policy_statements = [{ actions = ["secretsmanager:GetSecretValue"], principals = [] }]
      }
    }
  }

  expect_failures = [var.secrets]
}

run "refuses_a_rotation_without_a_schedule" {
  command = plan

  variables {
    secrets = {
      "ldo/tst/a" = {
        generate = true
        rotation = { rotation_lambda_arn = "arn:aws:lambda:eu-west-2:111122223333:function:rotate" }
      }
    }
  }

  expect_failures = [var.secrets]
}

run "refuses_a_rotation_with_two_schedules" {
  command = plan

  variables {
    secrets = {
      "ldo/tst/a" = {
        generate = true
        rotation = {
          rotation_lambda_arn      = "arn:aws:lambda:eu-west-2:111122223333:function:rotate"
          automatically_after_days = 30
          schedule_expression      = "rate(30 days)"
        }
      }
    }
  }

  expect_failures = [var.secrets]
}

run "refuses_a_schedule_when_rotation_is_switched_off" {
  command = plan

  variables {
    secrets = {
      "ldo/tst/a" = {
        write_value = false
        rotation    = { rotation_enabled = false, automatically_after_days = 30 }
      }
    }
  }

  expect_failures = [var.secrets]
}

run "refuses_a_rotation_window_that_is_not_hours" {
  command = plan

  variables {
    secrets = {
      "ldo/tst/a" = {
        generate = true
        rotation = {
          rotation_lambda_arn = "arn:aws:lambda:eu-west-2:111122223333:function:rotate"
          schedule_expression = "rate(10 days)"
          duration            = "90m"
        }
      }
    }
  }

  expect_failures = [var.secrets]
}

run "refuses_a_rotation_every_0_days" {
  command = plan

  variables {
    secrets = {
      "ldo/tst/a" = {
        generate = true
        rotation = {
          rotation_lambda_arn      = "arn:aws:lambda:eu-west-2:111122223333:function:rotate"
          automatically_after_days = 0
        }
      }
    }
  }

  expect_failures = [var.secrets]
}

run "refuses_a_description_that_is_too_long" {
  command = plan

  variables {
    secrets = {
      "ldo/tst/a" = { generate = true, description = join("", [for i in range(205) : "aaaaaaaaaa"]) }
    }
  }

  expect_failures = [var.secrets]
}

run "refuses_a_principal_type_iam_does_not_have" {
  command = plan

  variables {
    secrets = {
      "ldo/tst/a" = {
        generate          = true
        policy_statements = [{ actions = ["secretsmanager:GetSecretValue"], principals = [{ type = "Role", identifiers = ["arn:aws:iam::111122223333:role/app"] }] }]
      }
    }
  }

  expect_failures = [var.secrets]
}
