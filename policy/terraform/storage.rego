package main

import rego.v1

deny contains msg if {
	some res in resources_by_type("azurerm_storage_account")
	object.get(res.config, "shared_access_key_enabled", true) != false
	msg := sprintf("%s: azurerm_storage_account must set shared_access_key_enabled = false to enforce Azure AD RBAC", [res.address])
}

deny contains msg if {
	some res in resources_by_type("azurerm_storage_account")
	object.get(res.config, "min_tls_version", "") != "TLS1_2"
	msg := sprintf("%s: azurerm_storage_account must set min_tls_version = \"TLS1_2\"", [res.address])
}

deny contains msg if {
	some res in resources_by_type("azurerm_storage_account")
	object.get(res.config, "allow_nested_items_to_be_public", true) != false
	msg := sprintf("%s: azurerm_storage_account must set allow_nested_items_to_be_public = false", [res.address])
}

deny contains msg if {
	some res in resources_by_type("azurerm_storage_account")
	object.get(res.config, "https_traffic_only_enabled", true) == false
	msg := sprintf("%s: azurerm_storage_account must not set https_traffic_only_enabled = false", [res.address])
}
