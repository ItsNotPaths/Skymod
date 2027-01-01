-- pex: flying.onbeginstate f7386e07
-- Flying played the takeoff and waited for "End" before resetting. The event now resets it.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	local Flying = rt.state(C, "flying")

	function Flying:OnBeginState()
		world.Form.RegisterForAnimationEvent(self, self, "End")
		world.ObjectReference.PlayAnimation(self, "MothTakeoff")
	end

	function Flying:OnAnimationEvent(akSource, asEventName)
		if akSource == self and asEventName == "End" then self:GotoState("reset") end
	end
end
