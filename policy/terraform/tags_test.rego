package main

import rego.v1

test_tags_allows_all_required_tags_hcl if {
	violations := deny with input as {"resource": {"azurerm_resource_group": {"app": {
		"name": "rg-monitoring-platform",
		"tags": {
			"Environment": "production",
			"Project": "monitoring-platform-v2",
			"ManagedBy": "Terraform",
		},
	}}}}
	count(violations) == 0
}

test_tags_denies_missing_managed_by_hcl if {
	violations := deny with input as {"resource": {"azurerm_resource_group": {"app": {
		"name": "rg-monitoring-platform",
		"tags": {
			"Environment": "production",
			"Project": "monitoring-platform-v2",
		},
	}}}}
	count(violations) == 1
}

test_tags_denies_missing_all_tags_hcl if {
	violations := deny with input as {"resource": {"azurerm_resource_group": {"app": {"name": "rg-monitoring-platform"}}}}
	count(violations) == 3
}

test_tags_denies_empty_tag_value_plan_json if {
	violations := deny with input as {"resource_changes": [{
		"address": "azurerm_resource_group.app",
		"type": "azurerm_resource_group",
		"name": "app",
		"change": {
			"actions": ["create"],
			"after": {
				"name": "rg-monitoring-platform",
				"tags": {
					"Environment": "",
					"Project": "monitoring-platform-v2",
					"ManagedBy": "Terraform",
				},
			},
		},
	}]}
	count(violations) == 1
}
