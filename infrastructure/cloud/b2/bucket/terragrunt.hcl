include {
  path = find_in_parent_folders("root.hcl")
}

terraform {
  source = "${get_parent_terragrunt_dir()}//modules/b2-bucket"
}

locals {
  tfconfig             = jsondecode(file(get_env("OTARU_TF_CONFIG_FILE")))
  media_storage_bucket = local.tfconfig.b2.bucket.media_storage
  cnpg_backup_bucket   = local.tfconfig.b2.bucket.cnpg_backup
}

inputs = {
  buckets = {
    (local.media_storage_bucket) = {}
    (local.cnpg_backup_bucket) = {
      lifecycle_rules = [
        # Restates the module default: setting lifecycle_rules replaces it.
        {
          file_name_prefix              = ""
          days_from_hiding_to_deleting  = 1
          days_from_uploading_to_hiding = 0
        },
        # Backstop for verify-pitr restore clusters whose WAL prefix the job
        # did not remove. Nothing else writes under these names. Keep prefix order
        # sorted: the provider returns rules sorted and a different order shows as drift.
        {
          file_name_prefix              = "cnpg-backups/hydra-verify-pitr-"
          days_from_hiding_to_deleting  = 1
          days_from_uploading_to_hiding = 7
        },
        {
          file_name_prefix              = "cnpg-backups/teslamate-verify-pitr-"
          days_from_hiding_to_deleting  = 1
          days_from_uploading_to_hiding = 7
        },
      ]
    }
  }
}
