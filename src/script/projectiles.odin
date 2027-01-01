package script

import "../gamedb"
import "../worldstate"

// projectile_hit is a flight striking a live actor.
projectile_hit :: proc(c: ^Call, f: worldstate.Flight, target: Form_ID) {
	weapon_hit(c, f.shooter, target, f.weapon, {}, f.damage, worldstate.ref_base(c.ws, c.db, f.ref))
}

// queue_hit queues OnHit for what a flight struck, an actor or any other ref.
queue_hit :: proc(c: ^Call, f: worldstate.Flight, target: Form_ID) {
	append(&c.ws.hits, worldstate.Hit{target, f.shooter, f.weapon, worldstate.ref_base(c.ws, c.db, f.ref), {}})
}
