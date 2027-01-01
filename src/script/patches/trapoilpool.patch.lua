-- pex: ondestructionstagechanged fdec654c
-- At destruction stage 3 a pool used up by the fire played oilAnim and waited for
-- oilDisappearEvent before putting out its light and disabling itself. The event now does it;
-- `vanishing` says the pool is playing out.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.vanishing = rt.bool(false)

	local function burned_out(self)
		if not self.lightStaysOn and self.myLinkedRef then world.ObjectReference.Disable(self.myLinkedRef) end
		if self.deleteSelfAfterIgnition then
			world.ObjectReference.Disable(self)
		else
			world.ObjectReference.Reset(self)
			world.ObjectReference.ClearDestruction(self)
			self:GotoState("Waiting")
		end
	end

	function C:OnDestructionStageChanged(aiOldStage, aiCurrentStage)
		self.myLinkedRef = world.ObjectReference.GetLinkedRef(self)
		if aiCurrentStage == 2 then world.ObjectReference.PlaceAtMe(self, self.OilExplosion) end
		if aiCurrentStage < 3 and not self.lightIsOn and self.myLinkedRef then
			self.lightIsOn = true
			world.ObjectReference.Enable(self.myLinkedRef)
		end
		if aiCurrentStage ~= 3 then return end
		if not self.deleteSelfAfterIgnition then return burned_out(self) end
		if self.vanishing then return end
		self.vanishing = true
		world.Form.RegisterForAnimationEvent(self, self, self.oilDisappearEvent)
		world.ObjectReference.PlayAnimation(self, self.oilAnim)
	end

	function C:OnAnimationEvent(akSource, asEventName)
		if not self.vanishing or akSource ~= self or asEventName ~= self.oilDisappearEvent then return end
		self.vanishing = false
		burned_out(self)
	end
end
