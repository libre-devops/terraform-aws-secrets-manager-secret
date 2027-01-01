# A customer key that is made in the same apply as the secret it encrypts. aws is mocked, so the
# apply makes nothing and calls nothing.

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

# An apply, because neither the key's ARN nor the secret's is known at plan. It fails at its own plan
# if the module, or the caller that asks whether it was given a policy, needs them before that.
run "key_made_in_the_same_apply" {
  command = apply

  module {
    source = "./tests/new_key_caller"
  }

  assert {
    condition     = keys(output.attached) == ["read", "read-one"]
    error_message = "Every policy should be attached."
  }

  assert {
    condition = alltrue([
      for policy in values(output.attached) :
      jsondecode(policy).Statement[0].Resource == ["arn:aws:secretsmanager:eu-west-2:111122223333:secret:mock-AbCdEf"] &&
      jsondecode(policy).Statement[1].Resource == ["arn:aws:kms:eu-west-2:111122223333:key/1234abcd-12ab-34cd-56ef-1234567890ab"]
    ])
    error_message = "The policies should name the secret and the key once their ARNs are known."
  }
}
