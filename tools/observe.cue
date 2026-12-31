package bloodirection

import "list"

// Only data crosses the interface to the fixed predicate observer.
rows: [for name in list.SortStrings([for key, _ in _bindings {key}])
for input in (_bindings[name].inputs & [_, ...] & list.UniqueItems) {
	subject: name
	values: input & {[string]: bool}
}]
