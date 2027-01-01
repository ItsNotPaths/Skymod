-- pex: waiting.onactivate c64ddf3b
-- The bar went busy, played Pull and waited for Reset. The event now returns it to waiting.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	local Waiting, Busy = rt.state(C, "Waiting"), rt.state(C, "busy")

	function Waiting:OnActivate(triggerRef)
		self:GotoState("busy")
		self:doorOrDarts()
		world.Form.RegisterForAnimationEvent(self, self, "Reset")
		world.ObjectReference.PlayAnimation(self, "Pull")
	end

	function Busy:OnAnimationEvent(akSource, asEventName)
		if akSource == self and asEventName == "Reset" then self:GotoState("Waiting") end
	end
end
