policytest {
  targets = ["secrets_manager_secret.policy.hcl"]
}

# What the module builds when only the required inputs are given: a write-only value.
resource "aws_secretsmanager_secret_version" "module_defaults" {
  attrs = {
    secret_string_wo_version = 1
    secret_string            = null
    secret_binary            = null
  }
}

resource "aws_secretsmanager_secret_version" "value_written_again" {
  attrs = {
    secret_string_wo_version = 4
    secret_string            = null
    secret_binary            = null
  }
}

resource "aws_secretsmanager_secret_version" "value_in_state" {
  expect_failure = true
  attrs = {
    secret_string_wo_version = null
    secret_string            = "in-state-value"
    secret_binary            = null
  }
}

resource "aws_secretsmanager_secret_version" "binary_in_state" {
  expect_failure = true
  attrs = {
    secret_string_wo_version = null
    secret_string            = null
    secret_binary            = "aGVsbG8gd29ybGQ="
  }
}

# What the module builds when only the required inputs are given.
resource "aws_secretsmanager_secret" "module_defaults" {
  attrs = {
    recovery_window_in_days = 30
  }
}

# A hand-written secret that leaves the window to AWS, which waits 30 days.
resource "aws_secretsmanager_secret" "window_left_out" {
  attrs = {
    recovery_window_in_days = null
  }
}

resource "aws_secretsmanager_secret" "shortest_window" {
  expect_failure = true
  attrs = {
    recovery_window_in_days = 7
  }
}

resource "aws_secretsmanager_secret" "no_window" {
  expect_failure = true
  attrs = {
    recovery_window_in_days = 0
  }
}

# What the module builds for a secret with a policy.
resource "aws_secretsmanager_secret_policy" "module_defaults" {
  attrs = {
    block_public_policy = true
  }
}

resource "aws_secretsmanager_secret_policy" "public_policy_allowed" {
  expect_failure = true
  attrs = {
    block_public_policy = false
  }
}

# AWS does not block a public policy when nobody asks for it.
resource "aws_secretsmanager_secret_policy" "left_out" {
  expect_failure = true
  attrs = {
    block_public_policy = null
  }
}
