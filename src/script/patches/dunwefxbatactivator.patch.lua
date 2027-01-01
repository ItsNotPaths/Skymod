-- pex: waiting.onactivate 71712989
-- The bats took off and the handler waited for "End" with nothing after it; the activator stays
-- busy either way. Now it only plays the takeoff.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	rt.state(C, "waiting").OnActivate = function(self, obj)
		self:GotoState("busy")
		world.Sound.Play(self.mySFX, self)
		world.ObjectReference.PlayAnimation(self, "MothTakeoff")
	end
end
