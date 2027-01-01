-- pex: waiting.onactivate 7bd756d2
-- The canned dust played anim01 and waited for animEndEvent with nothing after the wait; the state
-- stays DoNothing either way. Now it only plays.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	local Waiting = rt.state(C, "waiting")

	function Waiting:OnActivate(triggerRef)
		self:GotoState("DoNothing")
		self.objSelf = rt.cast(self, "ObjectReference")
		world.Sound.Play(self.rockfallSound, self.objSelf)
		world.Game.ShakeCamera(nil, 1.0)
		world.Game.ShakeController(self.ControllerShakeL, self.ControllerShakeR, self.ControllerShakeDuration)
		if self.cannedHallwayDust then
			world.ObjectReference.PlayAnimation(self, self.anim01)
		else
			self:placeAllThings()
		end
	end
end
