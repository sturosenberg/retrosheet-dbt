# Wraps Terraform and dbt in `dotenv run` so they pick up .env.
# Shell exports take precedence over .env (--no-override), same as the loader.
#
#   make setup                          # venv + Python deps (incl. dbt-snowflake)
#   make tf-apply                       # Snowflake infrastructure
#   make load SEASONS=2021-2023         # load Retrosheet seasons
#   make build                          # dbt build
#   make rebuild RELOAD=2022,2023       # rebuild seasons after a Retrosheet correction
#   make export                         # fact/dimension tables to exports/*.csv for Tableau Public

# Use the project venv without needing to activate it.
export PATH := $(CURDIR)/.venv/bin:$(PATH)

DOTENV := dotenv run --no-override --
# SNOWFLAKE_ACCOUNT is for the loader and dbt; the provider warns about it (and v3 would use it).
TF     := $(DOTENV) env -u SNOWFLAKE_ACCOUNT terraform -chdir=terraform

SEASONS ?= 2023
RELOAD  ?=

.PHONY: help setup env tf-init tf-plan tf-apply load load-dry deps build rebuild export

help:
	@sed -n 's/^#   //p' Makefile

setup: .env
	python3 -m venv .venv
	pip install -r loader/requirements.txt dbt-snowflake

# Created once from the example; never overwrites an existing .env.
.env:
	cp .env.example .env
	@echo "Created .env - fill in your Snowflake org, account and user."

env: .env

tf-init: .env
	$(TF) init

tf-plan: .env
	$(TF) plan

tf-apply: .env
	$(TF) apply

load: .env
	python loader/load_retrosheet.py --seasons $(SEASONS)

load-dry:
	python loader/load_retrosheet.py --seasons $(SEASONS) --dry-run

deps:
	dbt deps

build: .env
	$(DOTENV) dbt build

rebuild: .env
	@test -n "$(RELOAD)" || { echo "Set RELOAD, e.g. make rebuild RELOAD=2022,2023"; exit 1; }
	$(DOTENV) dbt build --select stg_events+ --vars '{reload_seasons: [$(RELOAD)]}'

export: .env
	python scripts/export_tableau.py
