-- pex: rise 924575be
-- Rise ran five one-shot steps end to end: shake camera, wait 0.25, enable water churn, wait 0.25,
-- play rumble2 and translate self and the linked object, wait 2, play rumble3, wait 2. Now a stage
-- of rt.sequence plus one timer walks the steps in OnTick; riseStage reaching Done is the fact
-- fragment_0 reads to know Rise finished.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.RiseStage = rt.sequence("Ready", "Churn", "Move", "Settle", "Hold", "Done")
	C.__vars.riseStage = C.RiseStage.Ready
	C.__vars.riseT = rt.timer(0.0)
	local S = C.RiseStage

	function C:Rise()
		if self.riseStage ~= S.Ready then return end -- a second start while rising is dropped
		self.loopingsoundid = world.Sound.Play(self.rumble, self)
		world.Game.ShakeCamera()
		world.Game.ShakeController(0.5, 0.5, 2.0)
		self.riseStage = S.Churn
		self.riseT = 0.25
	end

	local old_ontick = C.__fn.ontick
	function C:OnTick()
		old_ontick(self)
		if self.riseStage == S.Ready or self.riseStage == S.Done then return end
		if self.riseT > 0 then return end
		if self.riseStage == S.Churn then
			world.ObjectReference.Enable(self.mywaterchurn, true)
			self.riseStage = S.Move
			self.riseT = self.riseT + 0.25
		elseif self.riseStage == S.Move then
			world.Sound.Play(self.rumble2, self)
			local objectOnColumn = world.ObjectReference.GetLinkedRef(self)
			local objectTargetZPos
			if objectOnColumn then
				objectTargetZPos = (world.ObjectReference.GetPositionZ(objectOnColumn) - world.ObjectReference.GetPositionZ(self)) + self.targetzpos
				world.ObjectReference.BlockActivation(objectOnColumn, true)
			end
			world.ObjectReference.TranslateTo(self, world.ObjectReference.GetPositionX(self), world.ObjectReference.GetPositionY(self), self.targetzpos,
				world.ObjectReference.GetAngleX(self), world.ObjectReference.GetAngleY(self), world.ObjectReference.GetAngleZ(self), 50.0)
			if objectOnColumn then
				world.ObjectReference.TranslateTo(objectOnColumn, world.ObjectReference.GetPositionX(objectOnColumn), world.ObjectReference.GetPositionY(objectOnColumn), objectTargetZPos,
					world.ObjectReference.GetAngleX(objectOnColumn), world.ObjectReference.GetAngleY(objectOnColumn), world.ObjectReference.GetAngleZ(objectOnColumn), 50.0)
			end
			self.riseStage = S.Settle
			self.riseT = self.riseT + 2.0
		elseif self.riseStage == S.Settle then
			world.Sound.Play(self.rumble3, self)
			self.riseStage = S.Hold
			self.riseT = self.riseT + 2.0 -- Papyrus's trailing Wait(2) before the function returned
		elseif self.riseStage == S.Hold then
			self.riseStage = S.Done
		end
	end
end
