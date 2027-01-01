-- pex: ontriggerenter ee88c6f1
-- Four blocks, each `MoveTo`+`Enable` then a wait for that alias's 3D, gated by SceneCounter
-- thresholds checked once each. They run in Papyrus source order, one blocking the next, so this
-- is one stage per alias; a stage whose threshold fails has no wait and falls straight through in
-- the same tick, as the original's zero-iteration while loop would.
local rt = require('skymod.rt')

return function(C)
	C.Stage = rt.sequence("Idle", "AwaitAtmah", "AwaitGirduin", "AwaitElvali", "AwaitTakes")
	C.__vars.stage = C.Stage.Idle
	C.__vars.TickRate = rt.float(0.1)

	local function player() return rt.static("Game", "GetPlayer") end
	local function counter(self) return rt.cast(self.MG07, "mg07questscript").SceneCounter end
	local function loading(alias)
		local ref = alias and alias:GetReference()
		return alias and not (ref and ref:Is3DLoaded())
	end

	function C:OnTriggerEnter(ActionRef)
		if self.stage ~= C.Stage.Idle then return end -- a run under way drops a re-entry
		if ActionRef ~= player() then return end
		if self.MG07:GetStage() < 10 then return end
		local ref = self.MG07SavosGhostAlias:GetReference()
		if ref then
			ref:MoveTo(self.MarkerSavos, 0.0, 0.0, 0.0, true)
			ref:Enable(true)
		end
		ref = self.MG07GhostEnableParentAlias:GetReference()
		if ref then ref:Enable(true) end
		self.stage = C.Stage.AwaitAtmah
		if counter(self) <= 5 then
			local ref = self.MG07HafnarGhostAlias:GetReference()
			if ref then
				ref:MoveTo(self.MarkerHafnar, 0.0, 0.0, 0.0, true)
				ref:Enable(true)
			end
			ref = self.MG07AtmahGhostAlias:GetReference()
			if ref then
				ref:MoveTo(self.MarkerAtmah, 0.0, 0.0, 0.0, true)
				ref:Enable(true)
			end
		end
		self:OnTick()
	end

	function C:OnTick()
		if self.stage == C.Stage.AwaitAtmah then
			if counter(self) <= 5 and loading(self.MG07AtmahGhostAlias) then return end
			self.stage = C.Stage.AwaitGirduin
			if counter(self) <= 2 then
				self.MG07GirduinGhostAlias:TryToMoveTo(self.MarkerGirduin)
				self.MG07GirduinGhostAlias:TryToEnable()
			end
		end
		if self.stage == C.Stage.AwaitGirduin then
			if counter(self) <= 2 and loading(self.MG07GirduinGhostAlias) then return end
			self.stage = C.Stage.AwaitElvali
			if counter(self) <= 3 then
				self.MG07ElvaliGhostAlias:TryToMoveTo(self.MarkerElvali)
				self.MG07ElvaliGhostAlias:TryToEnable()
			end
		end
		if self.stage == C.Stage.AwaitElvali then
			if counter(self) <= 3 and loading(self.MG07ElvaliGhostAlias) then return end
			self.stage = C.Stage.AwaitTakes
			if counter(self) <= 4 then
				self.MG07TakesGhostAlias:TryToMoveTo(self.MarkerTakes)
				self.MG07TakesGhostAlias:TryToEnable()
			end
		end
		if self.stage == C.Stage.AwaitTakes then
			if counter(self) <= 4 and loading(self.MG07TakesGhostAlias) then return end
			local MG07Script = rt.cast(self.MG07, "mg07questscript")
			MG07Script.SceneCounter = MG07Script.SceneCounter + 1
			if self.VisionScene then self.VisionScene:Start() end
			self:Disable()
			self.stage = C.Stage.Idle
		end
	end
end
