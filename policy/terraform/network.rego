package main

import rego.v1

protected_ports := {22, 5432, 9090, 9092, 9093, 9100, 8000, 3000}

public_sources := {"0.0.0.0/0", "*", "internet", "::/0", "any"}

is_public_source(prefix) if {
	is_string(prefix)
	lower(trim_space(prefix)) in public_sources
}

single_sources(rule) := {prefix |
	prefix := rule.source_address_prefix
	is_string(prefix)
	trim_space(prefix) != ""
}

plural_sources(rule) := {prefix |
	some prefix in object.get(rule, "source_address_prefixes", [])
	is_string(prefix)
	trim_space(prefix) != ""
}

rule_sources(rule) := single_sources(rule) | plural_sources(rule)

single_ports(rule) := {spec |
	spec := rule.destination_port_range
	spec != null
	trim_space(sprintf("%v", [spec])) != ""
}

plural_ports(rule) := {spec |
	some spec in object.get(rule, "destination_port_ranges", [])
	spec != null
	trim_space(sprintf("%v", [spec])) != ""
}

rule_destination_ports(rule) := single_ports(rule) | plural_ports(rule)

port_spec_matches_protected(spec) if {
	trim_space(sprintf("%v", [spec])) == "*"
}

port_spec_matches_protected(spec) if {
	s := trim_space(sprintf("%v", [spec]))
	regex.match("^[0-9]+$", s)
	port_num := to_number(s)
	port_num in protected_ports
}

port_spec_matches_protected(spec) if {
	s := trim_space(sprintf("%v", [spec]))
	regex.match("^[0-9]+-[0-9]+$", s)
	parts := split(s, "-")
	low := to_number(parts[0])
	high := to_number(parts[1])
	some p in protected_ports
	p >= low
	p <= high
}

is_inbound_allow(rule) if {
	dir := object.get(rule, "direction", "")
	acc := object.get(rule, "access", "")
	is_string(dir)
	is_string(acc)
	lower(dir) == "inbound"
	lower(acc) == "allow"
}

# Standalone azurerm_network_security_rule resources.
deny contains msg if {
	some res in resources_by_type("azurerm_network_security_rule")
	is_inbound_allow(res.config)
	some src in rule_sources(res.config)
	is_public_source(src)
	some port_spec in rule_destination_ports(res.config)
	port_spec_matches_protected(port_spec)
	msg := sprintf("%s: Inbound Allow rule from public source %q exposes protected port spec %q", [res.address, src, sprintf("%v", [port_spec])])
}

# Inline security_rule blocks inside azurerm_network_security_group resources.
deny contains msg if {
	some res in resources_by_type("azurerm_network_security_group")
	some rule in as_object_list(object.get(res.config, "security_rule", []))
	is_inbound_allow(rule)
	some src in rule_sources(rule)
	is_public_source(src)
	some port_spec in rule_destination_ports(rule)
	port_spec_matches_protected(port_spec)
	rule_name := object.get(rule, "name", "unnamed")
	msg := sprintf("%s (inline rule %q): Inbound Allow rule from public source %q exposes protected port spec %q", [res.address, rule_name, src, sprintf("%v", [port_spec])])
}
