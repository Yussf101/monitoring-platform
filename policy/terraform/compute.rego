package main

import rego.v1

deny contains msg if {
	some res in resources_by_type("azurerm_linux_virtual_machine")
	object.get(res.config, "disable_password_authentication", false) != true
	msg := sprintf("%s: azurerm_linux_virtual_machine must set disable_password_authentication = true", [res.address])
}
