-- pex: observerdotransform d5670ea8
-- ObserverDoTransform registered for the "SetRace" animation event, then waited a flat 10s as a
-- fallback, calling ObserverActuallyTransform either way (already converted, unchanged, and
-- itself guards re-entry with __transformtracked). The flat wait becomes a timer OnTick reads;
-- whichever comes first, the event or the timer, wins, and the second call is a no-op.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.TickRate = rt.float(0.5)
	C.__vars.transformFallback = rt.timer_off()
	local converted_tick = C.__fn.ontick -- the FightStart kill sequence's own split tick

	function C:ObserverDoTransform()
		self.transformFallback = 10.0
		local obs = world.ReferenceAlias.GetReference(self.Observer)
		if not obs then return end
		self.__observerOriginalRace = world.ActorBase.GetRace(world.Actor.GetActorBase(obs))
		world.ActorBase.SetInvulnerable(world.Actor.GetActorBase(obs), true)
		world.Spell.Cast(self.WerewolfChangeFX, obs)
		world.Form.RegisterForAnimationEvent(self, obs, "SetRace")
	end

	function C:OnTick()
		converted_tick(self)
		if self.transformFallback == nil or self.transformFallback > 0 then return end
		self.transformFallback = nil
		self:ObserverActuallyTransform()
	end
end
