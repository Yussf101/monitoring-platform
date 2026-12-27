package main

import rego.v1

has_valid_soft_delete_retention(cfg) if {
	days := object.get(cfg, "soft_delete_retention_days", 0)
	is_number(days)
	days >= 7
}

has_deny_network_acls(cfg) if {
	acls := as_object_list(object.get(cfg, "network_acls", []))
	count(acls) > 0
	every acl in acls {
		action := object.get(acl, "default_action", "")
		is_string(action)
		lower(action) == "deny"
	}
}

deny contains msg if {
	some res in resources_by_type("azurerm_key_vault")
	object.get(res.config, "rbac_authorization_enabled", false) != true
	msg := sprintf("%s: azurerm_key_vault must set rbac_authorization_enabled = true", [res.address])
}

deny contains msg if {
	some res in resources_by_type("azurerm_key_vault")
	not has_valid_soft_delete_retention(res.config)
	msg := sprintf("%s: azurerm_key_vault must set soft_delete_retention_days >= 7", [res.address])
}

deny contains msg if {
	some res in resources_by_type("azurerm_key_vault")
	object.get(res.config, "purge_protection_enabled", false) != true
	msg := sprintf("%s: azurerm_key_vault must set purge_protection_enabled = true", [res.address])
}

deny contains msg if {
	some res in resources_by_type("azurerm_key_vault")
	not has_deny_network_acls(res.config)
	msg := sprintf("%s: azurerm_key_vault must configure network_acls with default_action = \"Deny\"", [res.address])
}

deny contains msg if {
	some res in resources_by_type("azurerm_key_vault_secret")
	msg := sprintf("%s: azurerm_key_vault_secret is prohibited in Terraform; seed secrets out-of-band to keep plaintext out of tfstate", [res.address])
}
