package script

// Game.FindClosest* and FindRandom*: a search of the loaded refs around a point (refs.odin).

register_find :: proc(reg: ^Registry) {
	register(reg, "Game", "FindClosestReferenceOfType", n_find_closest_of_type)
	register(reg, "Game", "FindRandomReferenceOfType", n_find_random_of_type)
	register(reg, "Game", "FindClosestReferenceOfAnyTypeInList", n_find_closest_in_list)
	register(reg, "Game", "FindRandomReferenceOfAnyTypeInList", n_find_random_in_list)
	register(reg, "Game", "FindClosestActor", n_find_closest_actor)
	register(reg, "Game", "FindRandomActor", n_find_random_actor)
}

n_find_closest_of_type :: proc(c: ^Call, args: []Value) -> Value {return find(c, args, .Base, find_closest)}
n_find_random_of_type :: proc(c: ^Call, args: []Value) -> Value {return find(c, args, .Base, find_random)}
n_find_closest_in_list :: proc(c: ^Call, args: []Value) -> Value {return find(c, args, .List, find_closest)}
n_find_random_in_list :: proc(c: ^Call, args: []Value) -> Value {return find(c, args, .List, find_random)}
n_find_closest_actor :: proc(c: ^Call, args: []Value) -> Value {return find(c, args, .Actor, find_closest)}
n_find_random_actor :: proc(c: ^Call, args: []Value) -> Value {return find(c, args, .Actor, find_random)}

// find reads (form, x, y, z, radius), or (x, y, z, radius) for actors.
@(private = "file")
find :: proc(c: ^Call, args: []Value, by: Find_By, search: type_of(find_closest)) -> Value {
	at := 0 if by == .Actor else 1
	center := [3]f32{arg_f32(args, at, 0), arg_f32(args, at + 1, 0), arg_f32(args, at + 2, 0)}
	return form_or_none(search(c, by, arg_form(c, args, 0), center, arg_f32(args, at + 3, 0)))
}
