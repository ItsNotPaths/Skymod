-- pex: beginvision 57ec98d3
-- pex: visionone.onactivate a9b0211e
-- pex: endvision 2669b82c
-- pex: visionone.onupdate 9989113d
-- BeginVision and EndVision each waited 3 s mid-sequence; now two owed/timer pairs, read from
-- OnTick in the VisionOne state (the object stays in that state from OnLoad on). OnUpdate still
-- polls the heading angle at its native 1 Hz registration, and now just starts EndVision instead
-- of blocking inside it; the disable/delete that used to follow the wait happens once OnTick sees
-- EndVision finish.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.beginOwed = rt.bool(false)
	C.__vars.beginT = rt.timer(0.0)
	C.__vars.endOwed = rt.bool(false)
	C.__vars.endT = rt.timer(0.0)
	C.__vars.finishOwed = rt.bool(false)

	function C:BeginVision()
		if self.beginOwed then return end
		world.Game.DisablePlayerControls(true, true, false, false, true, true, false, false)
		world.ImageSpaceModifier.Apply(self.whiteout)
		self.beginOwed = true
		self.beginT = 3.0
	end

	function C:EndVision()
		if self.endOwed then return end
		world.ObjectReference.Disable(self.da13visionobjectsparent)
		world.ImageSpaceModifier.Apply(self.whiteout)
		self.endOwed = true
		self.endT = 3.0
	end

	local Vision = rt.state(C, "VisionOne")

	function Vision:OnTick()
		if self.beginOwed and self.beginT <= 0 then
			self.beginOwed = false
			world.ImageSpaceModifier.ApplyCrossFade(self.da13peryitevisionimod, 2.0)
			world.ObjectReference.Enable(self.da13visionobjectsparent)
			world.ObjectReference.Activate(self.peryite, world.Game.GetPlayer())
			world.Form.RegisterForSingleUpdate(self, 1.0) -- the heading poll in OnUpdate
		end
		if self.endOwed and self.endT <= 0 then
			self.endOwed = false
			world.ImageSpaceModifier.Remove(self.da13peryitevisionimod)
			world.Game.EnablePlayerControls()
			if self.finishOwed then
				self.finishOwed = false
				world.ObjectReference.Disable(self)
				world.ObjectReference.Delete(self)
			end
		end
	end

	-- setUpVars() is unchanged (still converted); only the stage checks below replace it.
	function Vision:OnActivate(actronaut)
		self:setUpVars()
		local player = world.Game.GetPlayer()
		if actronaut ~= player then return end

		local justStarted = false
		if world.Quest.GetCurrentStageID(self.da13) == 21 then
			world.Quest.SetCurrentStageID(self.da13, 30)
			self.triggerstage = 45
			self:BeginVision()
			justStarted = true
		end
		if not justStarted then
			local s = world.Quest.GetCurrentStageID(self.da13)
			if s > 21 and s < 45 then world.ObjectReference.Activate(self.peryite, player) end
		end

		if world.Quest.GetCurrentStageID(self.da13) >= 75 and world.Quest.GetCurrentStageID(self.da13) < 100 then
			world.Quest.SetCurrentStageID(self.da13, 80)
			self.triggerstage = 100
			self:BeginVision()
			justStarted = true
		end
		if not justStarted then
			local s = world.Quest.GetCurrentStageID(self.da13)
			if s > 75 and not world.Quest.IsStageDone(self.da13, 100) then world.ObjectReference.Activate(self.peryite, player) end
		end
	end

	function Vision:OnUpdate()
		local continueUpdating = true
		if not world.Quest.IsStageDone(self.da13, self.triggerstage) then
			local angle = world.ObjectReference.GetHeadingAngle(self.player, self.peryite)
			if not world.ObjectReference.IsInDialogueWithPlayer(self.peryite) and (angle > 50 or angle < -50) then
				world.ObjectReference.Activate(self.peryite, self.player)
			end
		else
			self:EndVision()
			continueUpdating = false
			if self.triggerstage == 100 then self.finishOwed = true end
		end
		if continueUpdating then world.Form.RegisterForSingleUpdate(self, 1.0) end
	end
end
