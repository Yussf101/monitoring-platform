package main

import rego.v1

test_keyvault_allows_hardened_vault_hcl_object_acls if {
	violations := deny with input as {"resource": {"azurerm_key_vault": {"main": {
		"rbac_authorization_enabled": true,
		"soft_delete_retention_days": 7,
		"purge_protection_enabled": true,
		"network_acls": {
			"default_action": "Deny",
			"bypass": "AzureServices",
		},
	}}}}
	count(violations) == 0
}

test_keyvault_allows_hardened_vault_plan_json if {
	violations := deny with input as {"resource_changes": [{
		"address": "module.security.azurerm_key_vault.main",
		"type": "azurerm_key_vault",
		"name": "main",
		"change": {
			"actions": ["create"],
			"after": {
				"rbac_authorization_enabled": true,
				"soft_delete_retention_days": 14,
				"purge_protection_enabled": true,
				"network_acls": [{
					"default_action": "Deny",
					"bypass": "AzureServices",
				}],
			},
		},
	}]}
	count(violations) == 0
}

test_keyvault_denies_rbac_disabled if {
	violations := deny with input as {"resource": {"azurerm_key_vault": {"bad": {
		"rbac_authorization_enabled": false,
		"soft_delete_retention_days": 7,
		"purge_protection_enabled": true,
		"network_acls": {"default_action": "Deny"},
	}}}}
	count(violations) == 1
}

test_keyvault_denies_short_soft_delete_retention if {
	violations := deny with input as {"resource": {"azurerm_key_vault": {"bad": {
		"rbac_authorization_enabled": true,
		"soft_delete_retention_days": 5,
		"purge_protection_enabled": true,
		"network_acls": {"default_action": "Deny"},
	}}}}
	count(violations) == 1
}

test_keyvault_denies_missing_purge_protection if {
	violations := deny with input as {"resource": {"azurerm_key_vault": {"bad": {
		"rbac_authorization_enabled": true,
		"soft_delete_retention_days": 7,
		"purge_protection_enabled": false,
		"network_acls": {"default_action": "Deny"},
	}}}}
	count(violations) == 1
}

test_keyvault_denies_allow_network_acls if {
	violations := deny with input as {"resource": {"azurerm_key_vault": {"bad": {
		"rbac_authorization_enabled": true,
		"soft_delete_retention_days": 7,
		"purge_protection_enabled": true,
		"network_acls": {"default_action": "Allow"},
	}}}}
	count(violations) == 1
}

test_keyvault_denies_missing_network_acls if {
	violations := deny with input as {"resource": {"azurerm_key_vault": {"bad": {
		"rbac_authorization_enabled": true,
		"soft_delete_retention_days": 7,
		"purge_protection_enabled": true,
	}}}}
	count(violations) == 1
}

test_keyvault_denies_any_key_vault_secret_hcl if {
	violations := deny with input as {"resource": {"azurerm_key_vault_secret": {"db_pw": {
		"name": "postgres-password",
		"value": "plaintext",
	}}}}
	count(violations) == 1
}

test_keyvault_denies_any_key_vault_secret_plan_json if {
	violations := deny with input as {"resource_changes": [{
		"address": "module.security.azurerm_key_vault_secret.db_pw",
		"type": "azurerm_key_vault_secret",
		"name": "db_pw",
		"change": {
			"actions": ["create"],
			"after": {"name": "postgres-password"},
		},
	}]}
	count(violations) == 1
}

test_keyvault_denies_null_default_action_without_builtin_error if {
	violations := deny with input as {"resource_changes": [{
		"address": "module.security.azurerm_key_vault.null_acl",
		"type": "azurerm_key_vault",
		"name": "null_acl",
		"change": {
			"actions": ["create"],
			"after": {
				"rbac_authorization_enabled": true,
				"soft_delete_retention_days": 7,
				"purge_protection_enabled": true,
				"network_acls": [{"default_action": null}],
			},
		},
	}]}
	count(violations) == 1
}
