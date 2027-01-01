-- pex: waiting.onactivate 1346fbcc
-- The valve blocked activation, turned and waited for Trans01/Trans02, then flipped. Now the event
-- ends the turn; `turning` drops an activation during it (Papyrus ran it in parallel).
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.turning = rt.bool(false)
	local Waiting = rt.state(C, "Waiting")

	function Waiting:OnActivate(triggerRef)
		if self.turning then return end
		self.turning = true
		world.ObjectReference.BlockActivation(self, true)
		world.Form.RegisterForAnimationEvent(self, self, self.flip and "Trans02" or "Trans01")
		world.ObjectReference.PlayAnimation(self, self.flip and "trigger02" or "trigger01")
	end

	function C:OnAnimationEvent(akSource, asEventName)
		if not self.turning or akSource ~= self or asEventName ~= (self.flip and "Trans02" or "Trans01") then return end
		self.turning = false
		self.flip = not self.flip
		world.ObjectReference.BlockActivation(self, false)
	end
end
