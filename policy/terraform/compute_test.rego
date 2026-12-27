package main

import rego.v1

test_compute_allows_ssh_key_only_vm_hcl if {
	violations := deny with input as {"resource": {"azurerm_linux_virtual_machine": {"core": {
		"name": "vm-monitoring-core",
		"disable_password_authentication": true,
	}}}}
	count(violations) == 0
}

test_compute_denies_password_auth_enabled_hcl if {
	violations := deny with input as {"resource": {"azurerm_linux_virtual_machine": {"bad_vm": {
		"name": "vm-bad",
		"disable_password_authentication": false,
	}}}}
	count(violations) == 1
}

test_compute_denies_missing_disable_password_auth_hcl if {
	violations := deny with input as {"resource": {"azurerm_linux_virtual_machine": {"bad_vm": {"name": "vm-bad"}}}}
	count(violations) == 1
}

test_compute_denies_password_auth_in_plan_json if {
	violations := deny with input as {"resource_changes": [{
		"address": "module.compute.azurerm_linux_virtual_machine.core",
		"type": "azurerm_linux_virtual_machine",
		"name": "core",
		"change": {
			"actions": ["create"],
			"after": {
				"name": "vm-monitoring-core",
				"disable_password_authentication": false,
			},
		},
	}]}
	count(violations) == 1
}
