-- pex: ondying 6f20fb8a
-- OnDying started the disintegrate, waited 1.65 s for it to play, then set its end stage. The wait
-- is now a state entered only then, so an alias ticks only while its actor is disintegrating.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__fn.ontick = nil
	local Disintegrating = rt.state(C, "Disintegrating")

	function C:OnDying(akKiller)
		if not self.vars["::disintegrateonload_var"] then return end
		local actor = world.ReferenceAlias.GetReference(self)
		if actor then
			world.Actor.SetAlpha(actor, 0.0, false)
			world.Actor.SetCriticalStage(actor, rt.get(actor, "CritStage_DisintegrateEnd"))
			world.Actor.AttachAshPile(actor, self.vars["::defaultashpile1_var"])
		end
		self.vars["ondying.t"] = 1.65
		self:GotoState("Disintegrating")
	end

	function Disintegrating:OnDying(akKiller) end

	function Disintegrating:OnTick()
		if self.vars["ondying.t"] > 0 then return end
		self.vars["ondying.t"] = nil
		local actor = world.ReferenceAlias.GetReference(self)
		if actor then world.Actor.SetCriticalStage(actor, rt.get(actor, "CritStage_DisintegrateEnd")) end
		self:GotoState("")
	end
end
