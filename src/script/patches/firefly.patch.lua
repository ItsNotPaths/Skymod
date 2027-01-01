-- pex: onstart 4e73b42e
-- OnStart enabled the critter and waited for its 3D (0.1 s polls, no timeout) before
-- starting its update loop. Now OnTick in Waiting3D polls.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.TickRate = rt.float(0.1)
	local Waiting = rt.state(C, "Waiting3D")

	function C:OnStart()
		world.ObjectReference.SetScale(self, world.Utility.RandomFloat(self.fMinScale, self.fMaxScale))
		if world.ObjectReference.GetDistance(world.Game.GetPlayer(), self) > self.fMaxPlayerDistance then return self:DisableAndDelete(true) end
		self:WarpToNewPlant()
		world.ObjectReference.Enable(self)
		self:GotoState("Waiting3D")
		self:OnTick()
	end

	function Waiting:OnTick()
		if world.ObjectReference.Is3DLoaded(self) then
			self:GotoState("")
			world.ObjectReference.SetMotionType(self, self.Motion_Keyframed, false)
			return world.Form.RegisterForSingleUpdate(self, 0.0)
		end
	end
end
