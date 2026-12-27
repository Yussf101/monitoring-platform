package main

import rego.v1

# Normalize a single block object or array of block objects into a list of objects.
# Conftest's HCL2 parser represents single blocks as objects or 1-element arrays,
# while Terraform plan JSON always represents nested blocks as arrays.
as_object_list(val) := val if {
	is_array(val)
} else := [val] if {
	is_object(val)
} else := []

is_delete_only(actions) if {
	count(actions) == 1
	actions[0] == "delete"
}

hcl_resources(resource_type) := {res |
	some name, raw_cfg in object.get(object.get(input, "resource", {}), resource_type, {})
	some cfg in as_object_list(raw_cfg)
	res := {
		"address": sprintf("%s.%s", [resource_type, name]),
		"type": resource_type,
		"name": name,
		"config": cfg,
	}
}

plan_resources(resource_type) := {res |
	some rc in object.get(input, "resource_changes", [])
	rc.type == resource_type
	not is_delete_only(rc.change.actions)
	is_object(rc.change.after)
	res := {
		"address": rc.address,
		"type": rc.type,
		"name": rc.name,
		"config": rc.change.after,
	}
}

# Extract non-deleted resources of a given Terraform type from raw HCL2 or Terraform plan JSON.
resources_by_type(resource_type) := hcl_resources(resource_type) | plan_resources(resource_type)
