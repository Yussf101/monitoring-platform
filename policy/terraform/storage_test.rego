package main

import rego.v1

test_storage_allows_hardened_storage_account_hcl if {
	violations := deny with input as {"resource": {"azurerm_storage_account": {"tfstate": {
		"shared_access_key_enabled": false,
		"min_tls_version": "TLS1_2",
		"allow_nested_items_to_be_public": false,
		"https_traffic_only_enabled": true,
	}}}}
	count(violations) == 0
}

test_storage_denies_shared_access_key_enabled_hcl if {
	violations := deny with input as {"resource": {"azurerm_storage_account": {"bad": {
		"shared_access_key_enabled": true,
		"min_tls_version": "TLS1_2",
		"allow_nested_items_to_be_public": false,
		"https_traffic_only_enabled": true,
	}}}}
	count(violations) == 1
}

test_storage_denies_weak_tls_version_hcl if {
	violations := deny with input as {"resource": {"azurerm_storage_account": {"bad": {
		"shared_access_key_enabled": false,
		"min_tls_version": "TLS1_0",
		"allow_nested_items_to_be_public": false,
		"https_traffic_only_enabled": true,
	}}}}
	count(violations) == 1
}

test_storage_denies_public_nested_items_hcl if {
	violations := deny with input as {"resource": {"azurerm_storage_account": {"bad": {
		"shared_access_key_enabled": false,
		"min_tls_version": "TLS1_2",
		"allow_nested_items_to_be_public": true,
		"https_traffic_only_enabled": true,
	}}}}
	count(violations) == 1
}

test_storage_denies_http_traffic_allowed_hcl if {
	violations := deny with input as {"resource": {"azurerm_storage_account": {"bad": {
		"shared_access_key_enabled": false,
		"min_tls_version": "TLS1_2",
		"allow_nested_items_to_be_public": false,
		"https_traffic_only_enabled": false,
	}}}}
	count(violations) == 1
}

test_storage_denies_insecure_account_in_plan_json if {
	violations := deny with input as {"resource_changes": [{
		"address": "module.security.azurerm_storage_account.backups",
		"type": "azurerm_storage_account",
		"name": "backups",
		"change": {
			"actions": ["create"],
			"after": {
				"shared_access_key_enabled": true,
				"min_tls_version": "TLS1_1",
				"allow_nested_items_to_be_public": true,
				"https_traffic_only_enabled": false,
			},
		},
	}]}
	count(violations) == 4
}
