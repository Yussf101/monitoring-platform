package main

import rego.v1

test_network_allows_https_from_internet_hcl if {
	violations := deny with input as {"resource": {"azurerm_network_security_rule": {"allow_https": {
		"direction": "Inbound",
		"access": "Allow",
		"source_address_prefix": "Internet",
		"destination_port_range": "443",
	}}}}
	count(violations) == 0
}

test_network_allows_http_from_internet_hcl if {
	violations := deny with input as {"resource": {"azurerm_network_security_rule": {"allow_http": {
		"direction": "Inbound",
		"access": "Allow",
		"source_address_prefix": "Internet",
		"destination_port_range": "80",
	}}}}
	count(violations) == 0
}

test_network_allows_ssh_from_specific_cidr_hcl if {
	violations := deny with input as {"resource": {"azurerm_network_security_rule": {"allow_admin_ssh": {
		"direction": "Inbound",
		"access": "Allow",
		"source_address_prefix": "203.0.113.10/32",
		"destination_port_range": "22",
	}}}}
	count(violations) == 0
}

test_network_allows_node_exporter_from_core_vm_ip_hcl if {
	violations := deny with input as {"resource": {"azurerm_network_security_rule": {"allow_node_exporter": {
		"direction": "Inbound",
		"access": "Allow",
		"source_address_prefix": "10.20.1.10/32",
		"destination_port_range": "9100",
	}}}}
	count(violations) == 0
}

test_network_allows_deny_all_inbound_wildcard if {
	violations := deny with input as {"resource": {"azurerm_network_security_rule": {"deny_all": {
		"direction": "Inbound",
		"access": "Deny",
		"source_address_prefix": "*",
		"destination_port_range": "*",
	}}}}
	count(violations) == 0
}

test_network_denies_ssh_from_wildcard_hcl if {
	violations := deny with input as {"resource": {"azurerm_network_security_rule": {"bad_ssh": {
		"direction": "Inbound",
		"access": "Allow",
		"source_address_prefix": "*",
		"destination_port_range": "22",
	}}}}
	count(violations) > 0
}

test_network_denies_postgres_from_any_cidr_hcl if {
	violations := deny with input as {"resource": {"azurerm_network_security_rule": {"bad_pg": {
		"direction": "Inbound",
		"access": "Allow",
		"source_address_prefix": "0.0.0.0/0",
		"destination_port_range": "5432",
	}}}}
	count(violations) > 0
}

test_network_denies_wildcard_port_from_internet_hcl if {
	violations := deny with input as {"resource": {"azurerm_network_security_rule": {"bad_all": {
		"direction": "Inbound",
		"access": "Allow",
		"source_address_prefix": "Internet",
		"destination_port_range": "*",
	}}}}
	count(violations) > 0
}

test_network_denies_inline_security_rule_exposing_prometheus_hcl if {
	violations := deny with input as {"resource": {"azurerm_network_security_group": {"public": {"security_rule": [
		{
			"name": "AllowHTTPS",
			"direction": "Inbound",
			"access": "Allow",
			"source_address_prefix": "Internet",
			"destination_port_range": "443",
		},
		{
			"name": "ExposePrometheus",
			"direction": "Inbound",
			"access": "Allow",
			"source_address_prefixes": ["0.0.0.0/0"],
			"destination_port_ranges": ["9090"],
		},
	]}}}}
	count(violations) > 0
}

test_network_denies_port_range_overlapping_protected_port if {
	violations := deny with input as {"resource": {"azurerm_network_security_rule": {"bad_range": {
		"direction": "Inbound",
		"access": "Allow",
		"source_address_prefix": "0.0.0.0/0",
		"destination_port_range": "9090-9095",
	}}}}
	count(violations) > 0
}

test_network_denies_grafana_in_plan_json if {
	violations := deny with input as {"resource_changes": [{
		"address": "module.network.azurerm_network_security_rule.bad_grafana",
		"type": "azurerm_network_security_rule",
		"name": "bad_grafana",
		"change": {
			"actions": ["create"],
			"after": {
				"direction": "Inbound",
				"access": "Allow",
				"source_address_prefix": "Internet",
				"destination_port_range": "3000",
			},
		},
	}]}
	count(violations) > 0
}

test_network_denies_inline_kafka_in_plan_json if {
	violations := deny with input as {"resource_changes": [{
		"address": "module.network.azurerm_network_security_group.public",
		"type": "azurerm_network_security_group",
		"name": "public",
		"change": {
			"actions": ["update"],
			"after": {"security_rule": [{
				"name": "ExposeKafka",
				"direction": "Inbound",
				"access": "Allow",
				"source_address_prefix": "*",
				"destination_port_range": "9092",
			}]},
		},
	}]}
	count(violations) > 0
}

test_network_ignores_deleted_rule_in_plan_json if {
	violations := deny with input as {"resource_changes": [{
		"address": "module.network.azurerm_network_security_rule.old_bad",
		"type": "azurerm_network_security_rule",
		"name": "old_bad",
		"change": {
			"actions": ["delete"],
			"after": null,
		},
	}]}
	count(violations) == 0
}

test_network_handles_null_fields_without_builtin_error if {
	violations := deny with input as {"resource_changes": [{
		"address": "module.network.azurerm_network_security_rule.null_fields",
		"type": "azurerm_network_security_rule",
		"name": "null_fields",
		"change": {
			"actions": ["create"],
			"after": {
				"direction": null,
				"access": null,
				"source_address_prefix": null,
				"destination_port_range": null,
			},
		},
	}]}
	count(violations) == 0
}
