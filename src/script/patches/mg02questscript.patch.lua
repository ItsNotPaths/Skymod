-- pex: triggervision b57e1104
-- TriggerVision set dressing then blocked on Nerien's 3D, then two more waits before starting the
-- scene. It is now a stage sequence; visionBusy is the fact the two trigger scripts wait on before
-- disabling themselves, since Papyrus's synchronous call means the caller resumes only after this
-- whole chain (including the two later waits) finishes.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.Stage = rt.sequence("Idle", "AwaitLoad", "Intro", "Outro")
	C.__vars.stage = C.Stage.Idle
	C.__vars.visionBusy = rt.bool(false)
	C.__vars.t = rt.timer(0.0)
	C.__vars.TickRate = rt.float(0.1)

	function C:TriggerVision()
		if self.visionBusy then return end -- a second start while one runs is dropped
		self.visionBusy = true
		self.TolfdirUpdate = 3
		world.Quest.Start(self.MG02MonkSceneQuest)
		world.ObjectReference.Enable(self.MG02VisionCollisionPlane)
		rt.call(self.MG02NerienAlias, "TryToEnable")
		local actor = world.ReferenceAlias.GetReference(self.MG02NerienAlias)
		if actor then world.Actor.SetAlpha(actor, 0) end
		self.stage = C.Stage.AwaitLoad
	end

	function C:OnTick()
		if self.stage == C.Stage.Idle then return end
		if self.stage == C.Stage.AwaitLoad then
			local nerien = world.ReferenceAlias.GetReference(self.MG02NerienAlias)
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
			world.VisualEffect.Play(self.MGTeleportInEffect, world.ReferenceAlias.GetReference(self.MG02NerienAlias), 3.6)
			local actor = world.ReferenceAlias.GetReference(self.MG02NerienAlias)
			if actor then world.Actor.SetAlpha(actor, 1, true) end
			self.stage = C.Stage.Outro
			self.t = self.t + 1.5
			return
		end
		if self.stage == C.Stage.Outro then
			world.Scene.Start(self.pMG02VisionScene)
			self.stage = C.Stage.Idle
			self.visionBusy = false
		end
	end
end
