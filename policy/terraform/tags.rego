package main

import rego.v1

required_rg_tags := {"Environment", "Project", "ManagedBy"}

has_non_empty_tag(tags, key) if {
	is_object(tags)
	val := tags[key]
	is_string(val)
	trim_space(val) != ""
}

deny contains msg if {
	some res in resources_by_type("azurerm_resource_group")
	tags := object.get(res.config, "tags", {})
	some tag in required_rg_tags
	not has_non_empty_tag(tags, tag)
	msg := sprintf("%s: azurerm_resource_group is missing required governance tag %q", [res.address, tag])
}
