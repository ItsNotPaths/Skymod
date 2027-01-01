-- pex: ontriggerenter 486ae241
-- MG06VisionTrigger (set before the work it guards, as Papyrus already does) is the permanent
-- one-shot flag. The 3D wait plus two more delays become one stage sequence.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.Stage = rt.sequence("Idle", "AwaitLoad", "Intro", "Outro")
	C.__vars.stage = C.Stage.Idle
	C.__vars.t = rt.timer(0.0)
	C.__vars.TickRate = rt.float(0.1)

	local function player() return world.Game.GetPlayer() end

	function C:OnTriggerEnter(AkActionRef)
		if AkActionRef ~= player() then return end
		if world.Quest.GetCurrentStageID(self.MG06) ~= 60 then return end
		local MG06Script = rt.cast(self.MG06, "mg06questscript")
		if MG06Script.MG06VisionTrigger ~= 0 then return end
		MG06Script.MG06VisionTrigger = 1
		rt.call(self.MG06NerienAlias, "TryToEnable")
		local actor = world.ReferenceAlias.GetReference(self.MG06NerienAlias)
		if actor then world.Actor.SetAlpha(actor, 0) end
		world.Game.DisablePlayerControls()
		self.stage = C.Stage.AwaitLoad
	end

	function C:OnTick()
		if self.stage == C.Stage.Idle then return end
		if self.stage == C.Stage.AwaitLoad then
			local nerien = world.ReferenceAlias.GetReference(self.MG06NerienAlias)
			if not (nerien and world.ObjectReference.Is3DLoaded(nerien)) then return end
			world.ImageSpaceModifier.Apply(self.introFX)
			self.stage = C.Stage.Intro
			self.t = self.FDelay
			return
		end
		if self.t > 0 then return end
		if self.stage == C.Stage.Intro then
			world.ImageSpaceModifier.PopTo(self.introFX, self.LoopFX)
			world.ShaderParticleGeometry.Apply(self.PSGD, self.FadeInTime)
			world.VisualEffect.Play(self.MGTeleportInEffect, world.ReferenceAlias.GetReference(self.MG06NerienAlias), 3.6)
			local actor = world.ReferenceAlias.GetReference(self.MG06NerienAlias)
			if actor then world.Actor.SetAlpha(actor, 1, true) end
			self.stage = C.Stage.Outro
			self.t = self.t + 1.5
			return
		end
		if self.stage == C.Stage.Outro then
			world.Scene.Start(self.MG06VisionScene)
			self.stage = C.Stage.Idle
		end
	end
end
