# check blocks run after every plan and apply and emit a warning (without blocking) when an
# invariant is violated. They are the place to enforce module-wide consistency.

# The module does nothing without at least one secret.
check "has_secrets" {
  assert {
    condition     = length(var.secrets) > 0
    error_message = "No secrets were supplied, so this module creates nothing."
  }
}

# A value in state can be read by anyone who can read the state, so write-only is the baseline.
check "values_kept_out_of_state" {
  assert {
    condition     = length(local.in_state) + length(local.binary_in_state) == 0
    error_message = "A secret takes its value from secret_values_in_state or secret_binaries_in_state, so the value is stored in Terraform state. Fine for a value that is in state already."
  }
}

# A deleted secret can be restored only inside its recovery window, so the longest is the baseline.
check "recovery_window_30_days" {
  assert {
    condition     = alltrue([for s in values(var.secrets) : s.recovery_window_in_days == 30])
    error_message = "A secret has recovery_window_in_days under 30, which shortens the time to notice a deletion and restore the secret; 0 leaves none. Fine for a test secret."
  }
}

# AWS does not block a public policy unless asked to, so asking is the baseline.
check "public_policy_blocked" {
  assert {
    condition     = alltrue([for s in values(var.secrets) : (s.policy == null && length(s.policy_statements) == 0) ? true : s.block_public_policy])
    error_message = "A secret with a policy has block_public_policy = false, so AWS accepts a policy that gives broad access to the secret."
  }
}

# A short generated value is weak; this only reminds.
check "generated_secrets_have_length" {
  assert {
    condition     = alltrue([for s in values(var.secrets) : !s.generate || s.length >= 16])
    error_message = "A generated secret has a length under 16. Consider a longer one."
  }
}
