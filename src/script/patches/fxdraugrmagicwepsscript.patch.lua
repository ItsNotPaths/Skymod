-- pex: onequipped b44c0dd0
-- OnEquipped polled IsWeaponDrawn every 0.1s, then (once, per doOnce) waited 0.3s and played the
-- streak effect. Both waits are now timers, gated by OnTick.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.TickRate = rt.float(0.1)
	C.__vars.pendingActor = rt.form("Actor")
	C.__vars.waiting = rt.bool(false)
	C.__vars.fxT = rt.timer_off() -- nil: no streak-effect wait pending
	local Busy = rt.state(C, "Busy") -- OnTick only while a wait is actually pending

	function C:OnEquipped(akActor)
		if self.waiting or self.fxT ~= nil then return end -- a second start is dropped
		self.pendingActor = akActor
		self.waiting = true
		self:GotoState("Busy")
	end

	function Busy:OnTick()
		if self.waiting then
			if not world.Actor.IsWeaponDrawn(self.pendingActor) then return end
			self.waiting = false
			if self.doonce == 0 then
				self.fxT = 0.3
			else
				self:GotoState("")
			end
			return
		end
		if self.fxT == nil or self.fxT > 0 then return end
		self.fxT = nil
		world.VisualEffect.Play(self.fxdraugrmagicswordstreakeffect, self.pendingActor, -1)
		self.doonce = 1
		self:GotoState("")
	end
end
