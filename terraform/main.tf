terraform {
  required_providers {
    snowflake = {
      source = "snowflakedb/snowflake"
      # Pin this to the version `terraform init` selects, so later runs are repeatable.
      version = "~> 2.23"
    }
  }
}

# Credentials come from environment variables:
#   SNOWFLAKE_ORGANIZATION_NAME, SNOWFLAKE_ACCOUNT_NAME, SNOWFLAKE_USER,
#   and SNOWFLAKE_PASSWORD or SNOWFLAKE_AUTHENTICATOR (externalbrowser for SSO).
# ACCOUNTADMIN is needed for the resource monitor; everything else could run as SYSADMIN/SECURITYADMIN.
provider "snowflake" {
  role = "ACCOUNTADMIN"
}

locals {
  roles = {
    LOADER      = "Loads Retrosheet files into RAW"
    TRANSFORMER = "Runs dbt: reads RAW, builds staging/intermediate/marts"
    REPORTER    = "Read-only access to marts for Tableau"
  }

  # name => size. Each role gets its own warehouse so credit usage is attributable.
  warehouses = {
    LOADING_WH      = "XSMALL"
    TRANSFORMING_WH = "SMALL"
    CI_WH           = "XSMALL"
    REPORTING_WH    = "XSMALL"
  }

  warehouse_users = {
    LOADING_WH      = "LOADER"
    TRANSFORMING_WH = "TRANSFORMER"
    CI_WH           = "TRANSFORMER"
    REPORTING_WH    = "REPORTER"
  }
}

# --- Cost control ------------------------------------------------------------

resource "snowflake_resource_monitor" "monthly" {
  name            = "RETROSHEET_MONTHLY"
  credit_quota    = var.monthly_credit_quota
  notify_triggers = [75, 90]
  suspend_trigger = 100
}

resource "snowflake_warehouse" "wh" {
  for_each = local.warehouses

  name                = each.key
  warehouse_size      = each.value
  auto_suspend        = 60
  auto_resume         = true
  initially_suspended = true
  resource_monitor    = snowflake_resource_monitor.monthly.name
}

# --- Database and RAW schema ------------------------------------------------

resource "snowflake_database" "retrosheet" {
  name = "RETROSHEET"
}

resource "snowflake_schema" "raw" {
  database = snowflake_database.retrosheet.name
  name     = "RAW"
}

# --- Roles -------------------------------------------------------------------

resource "snowflake_account_role" "role" {
  for_each = local.roles

  name    = each.key
  comment = each.value
}

# Roll every custom role up to SYSADMIN, and grant them to you.
resource "snowflake_grant_account_role" "to_sysadmin" {
  for_each = local.roles

  role_name        = snowflake_account_role.role[each.key].name
  parent_role_name = "SYSADMIN"
}

# Find your user by name or login name, ignoring case. SNOWFLAKE_USER is the
# login name (often an email), but grants need the user's actual name.
data "snowflake_users" "all" {
  with_describe   = false
  with_parameters = false
}

locals {
  my_user_names = distinct([
    for u in data.snowflake_users.all.users : u.show_output[0].name
    if contains([upper(u.show_output[0].name), upper(u.show_output[0].login_name)], upper(var.snowflake_user))
  ])
}

resource "snowflake_grant_account_role" "to_me" {
  for_each = local.roles

  role_name = snowflake_account_role.role[each.key].name
  user_name = local.my_user_names[0]

  lifecycle {
    precondition {
      condition     = length(local.my_user_names) == 1
      error_message = "Expected exactly one Snowflake user whose name or login name is \"${var.snowflake_user}\" (found ${length(local.my_user_names)}). Set TF_VAR_snowflake_user to your user name (SHOW USERS)."
    }
  }
}

# SSO: let drivers cache the browser login so the loader, dbt and Terraform
# don't each open a new browser tab. Account-wide setting.
resource "snowflake_account_parameter" "allow_id_token" {
  count = var.allow_id_token ? 1 : 0

  key   = "ALLOW_ID_TOKEN"
  value = "true"
}

# --- Grants ------------------------------------------------------------------

resource "snowflake_grant_privileges_to_account_role" "warehouse_usage" {
  for_each = local.warehouse_users

  account_role_name = snowflake_account_role.role[each.value].name
  privileges        = ["USAGE"]
  on_account_object {
    object_type = "WAREHOUSE"
    object_name = snowflake_warehouse.wh[each.key].name
  }
}

resource "snowflake_grant_privileges_to_account_role" "database_usage" {
  for_each = local.roles

  account_role_name = snowflake_account_role.role[each.key].name
  # TRANSFORMER creates schemas (dbt targets and per-PR CI schemas).
  privileges = each.key == "TRANSFORMER" ? ["USAGE", "CREATE SCHEMA"] : ["USAGE"]
  on_account_object {
    object_type = "DATABASE"
    object_name = snowflake_database.retrosheet.name
  }
}

# LOADER writes RAW. write_pandas needs a temporary stage and file format.
resource "snowflake_grant_privileges_to_account_role" "loader_raw" {
  account_role_name = snowflake_account_role.role["LOADER"].name
  privileges        = ["USAGE", "CREATE TABLE", "CREATE STAGE", "CREATE FILE FORMAT"]
  on_schema {
    schema_name = snowflake_schema.raw.fully_qualified_name
  }
}

# TRANSFORMER reads RAW, including tables the loader creates later.
resource "snowflake_grant_privileges_to_account_role" "transformer_raw_usage" {
  account_role_name = snowflake_account_role.role["TRANSFORMER"].name
  privileges        = ["USAGE"]
  on_schema {
    schema_name = snowflake_schema.raw.fully_qualified_name
  }
}

resource "snowflake_grant_privileges_to_account_role" "transformer_raw_select_existing" {
  account_role_name = snowflake_account_role.role["TRANSFORMER"].name
  privileges        = ["SELECT"]
  on_schema_object {
    all {
      object_type_plural = "TABLES"
      in_schema          = snowflake_schema.raw.fully_qualified_name
    }
  }
}

resource "snowflake_grant_privileges_to_account_role" "transformer_raw_select_future" {
  account_role_name = snowflake_account_role.role["TRANSFORMER"].name
  privileges        = ["SELECT"]
  on_schema_object {
    future {
      object_type_plural = "TABLES"
      in_schema          = snowflake_schema.raw.fully_qualified_name
    }
  }
}

# REPORTER can see schemas dbt creates; table-level SELECT comes from dbt's
# `grants` config on the dimension, so access is declared next to the models.
resource "snowflake_grant_privileges_to_account_role" "reporter_future_schemas" {
  account_role_name = snowflake_account_role.role["REPORTER"].name
  privileges        = ["USAGE"]
  on_schema {
    future_schemas_in_database = snowflake_database.retrosheet.name
  }
}
