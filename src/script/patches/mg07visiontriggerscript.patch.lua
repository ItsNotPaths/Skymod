-- pex: ontriggerenter ee88c6f1
-- Four blocks, each `MoveTo`+`Enable` then a wait for that alias's 3D, gated by SceneCounter
-- thresholds checked once each. They run in Papyrus source order, one blocking the next, so this
-- is one stage per alias; a stage whose threshold fails has no wait and falls straight through in
-- the same tick, as the original's zero-iteration while loop would.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.Stage = rt.sequence("Idle", "AwaitAtmah", "AwaitGirduin", "AwaitElvali", "AwaitTakes")
	C.__vars.stage = C.Stage.Idle
	C.__vars.TickRate = rt.float(0.1)

	local function player() return world.Game.GetPlayer() end
	local function counter(self) return rt.cast(self.MG07, "mg07questscript").SceneCounter end
	local function loading(alias)
		local ref = alias and world.ReferenceAlias.GetReference(alias)
		return alias and not (ref and world.ObjectReference.Is3DLoaded(ref))
	end

	function C:OnTriggerEnter(ActionRef)
		if self.stage ~= C.Stage.Idle then return end -- a run under way drops a re-entry
		if ActionRef ~= player() then return end
		if world.Quest.GetCurrentStageID(self.MG07) < 10 then return end
		local ref = world.ReferenceAlias.GetReference(self.MG07SavosGhostAlias)
		if ref then
			world.ObjectReference.MoveTo(ref, self.MarkerSavos, 0.0, 0.0, 0.0, true)
			world.ObjectReference.Enable(ref, true)
		end
		ref = world.ReferenceAlias.GetReference(self.MG07GhostEnableParentAlias)
		if ref then world.ObjectReference.Enable(ref, true) end
		self.stage = C.Stage.AwaitAtmah
		if counter(self) <= 5 then
			local ref = world.ReferenceAlias.GetReference(self.MG07HafnarGhostAlias)
			if ref then
				world.ObjectReference.MoveTo(ref, self.MarkerHafnar, 0.0, 0.0, 0.0, true)
				world.ObjectReference.Enable(ref, true)
			end
			ref = world.ReferenceAlias.GetReference(self.MG07AtmahGhostAlias)
			if ref then
				world.ObjectReference.MoveTo(ref, self.MarkerAtmah, 0.0, 0.0, 0.0, true)
				world.ObjectReference.Enable(ref, true)
			end
		end
		self:OnTick()
	end

	function C:OnTick()
		if self.stage == C.Stage.AwaitAtmah then
			if counter(self) <= 5 and loading(self.MG07AtmahGhostAlias) then return end
			self.stage = C.Stage.AwaitGirduin
			if counter(self) <= 2 then
				rt.call(self.MG07GirduinGhostAlias, "TryToMoveTo", self.MarkerGirduin)
				rt.call(self.MG07GirduinGhostAlias, "TryToEnable")
			end
		end
		if self.stage == C.Stage.AwaitGirduin then
			if counter(self) <= 2 and loading(self.MG07GirduinGhostAlias) then return end
			self.stage = C.Stage.AwaitElvali
			if counter(self) <= 3 then
				rt.call(self.MG07ElvaliGhostAlias, "TryToMoveTo", self.MarkerElvali)
				rt.call(self.MG07ElvaliGhostAlias, "TryToEnable")
			end
		end
		if self.stage == C.Stage.AwaitElvali then
			if counter(self) <= 3 and loading(self.MG07ElvaliGhostAlias) then return end
			self.stage = C.Stage.AwaitTakes
			if counter(self) <= 4 then
				rt.call(self.MG07TakesGhostAlias, "TryToMoveTo", self.MarkerTakes)
				rt.call(self.MG07TakesGhostAlias, "TryToEnable")
			end
		end
		if self.stage == C.Stage.AwaitTakes then
			if counter(self) <= 4 and loading(self.MG07TakesGhostAlias) then return end
			local MG07Script = rt.cast(self.MG07, "mg07questscript")
			MG07Script.SceneCounter = MG07Script.SceneCounter + 1
			if self.VisionScene then world.Scene.Start(self.VisionScene) end
			world.ObjectReference.Disable(self)
			self.stage = C.Stage.Idle
		end
	end
end
