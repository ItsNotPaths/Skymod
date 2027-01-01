-- pex: summon cad43820
-- Summon placed the summon effect, waited 1 s and enabled the actor. Now `summoning` is that
-- second, nil when no summon runs; callers wait for it to be nil.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.summoning = rt.timer_off()
	C.__vars.TickRate = rt.float(0.1)

	function C:Summon()
		if world.Actor.IsDead(self) or self.summoned or self.summoning ~= nil then return end
		world.ObjectReference.PlaceAtMe(self, self.summonFX)
		self.summoning = 1.0
	end

	function C:OnTick()
		if self.summoning == nil or self.summoning > 0 then return end
		self.summoning = nil
		world.ObjectReference.Enable(self, true)
		self.summoned = true
	end
end
