# CORRIGE FORMATEUR - ne pas distribuer.
package nereide.authz

import rego.v1

default allow := false

is_read if {
	input.method == "GET"
	input.path == "/orders"
}

is_read if {
	input.method == "GET"
	startswith(input.path, "/orders/")
}

allow if {
	is_read
	some role in input.roles
	role in {"reader", "manager"}
}

allow if {
	input.method == "DELETE"
	startswith(input.path, "/orders/")
	"manager" in input.roles
}
