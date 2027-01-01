-- pex: onstart bd75fd2e
-- OnStart enabled the critter and waited for its 3D (0.1 s polls, 10 at most, then deleted it) before
-- starting its update loop. Now OnTick in Waiting3D polls; `wait_left` is the time left.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.wait_left = rt.timer(0.0)
	C.__vars.TickRate = rt.float(0.1)
	local Waiting = rt.state(C, "Waiting3D")
	local limited = true

	function C:OnStart()
		self.iPlantTypeCount = world.FormList.GetSize(self.PlantTypes)
		world.ObjectReference.SetScale(self, world.Utility.RandomFloat(self.fMinScale, self.fMaxScale))
		if world.ObjectReference.GetDistance(world.Game.GetPlayer(), self) > self.fMaxPlayerDistance then return self:DisableAndDelete(true) end
		self:WarpToNewPlant()
		world.ObjectReference.Enable(self)
		self.wait_left = 1.0
		self:GotoState("Waiting3D")
		self:OnTick()
	end

	function Waiting:OnTick()
		if world.ObjectReference.Is3DLoaded(self) then
			self:GotoState("")
			world.ObjectReference.SetMotionType(self, self.Motion_Keyframed, false)
			return world.Form.RegisterForSingleUpdate(self, 0.0)
		end
		if limited and self.wait_left <= 0 then
			self:GotoState("")
			self:DisableAndDelete(false)
		end
	end
end
